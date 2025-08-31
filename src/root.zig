pub const logger = @import("logger.zig");
pub const term = @import("term.zig");
pub const signal = @import("signal.zig");
const ansi = @import("ansi.zig");
const std = @import("std");

const Instant = std.time.Instant;
const Allocator = std.mem.Allocator;
const ArrayListManged = std.array_list.Managed;
const File = std.fs.File;
const WindowSize = term.WindowSize;

fn getDots(b0: u1, b1: u1, b2: u1, b3: u1, b4: u1, b5: u1, b6: u1, b7: u1) u21 {
    return 0x2800 | @as(u21, b0) << 0 |
                    @as(u21, b1) << 3 |
                    @as(u21, b2) << 1 |
                    @as(u21, b3) << 4 |
                    @as(u21, b4) << 2 |
                    @as(u21, b5) << 5 |
                    @as(u21, b6) << 6 |
                    @as(u21, b7) << 7;
}

fn getBlocks(b0: u1, b1: u1, b2: u1, b3: u1, b4: u1, b5: u1) u21 {
    const bits = @as(u21, b0) << 0 |
                 @as(u21, b1) << 1 |
                 @as(u21, b2) << 2 |
                 @as(u21, b3) << 3 |
                 @as(u21, b4) << 4 |
                 @as(u21, b5) << 5;

    return switch (bits) {
        0 => ' ',
        0b111111 => 0x2588,
        0b010101 => 0x258C,
        0b101010 => 0x2590,
        1 ... 0b010101 - 1 => 0x1FB00 + bits - 1,
        0b010101 + 1 ... 0b101010 - 1 => 0x1FB00 + bits - 2,
        else => 0x1FB00 + bits - 3,
    };
}

pub fn running() bool {
    return !term.exited;
}

pub const Color = struct {
    r: u8,
    g: u8,
    b: u8,

    fn distanceSq(self: Color, other: Color) u32 {
        const dr = @as(i32, self.r) - @as(i32, other.r);
        const dg = @as(i32, self.g) - @as(i32, other.g);
        const db = @as(i32, self.b) - @as(i32, other.b);
        return @intCast(dr * dr + dg * dg + db * db);
    }
};

pub const Pixel = union(enum) {
    present: Color,
    absent: void,

    pub fn init(r: u8, g: u8, b: u8) Pixel {
        return Pixel { .present = Color { .r = r, .g = g, .b = b } };
    }

    pub fn isPresent(self: Pixel) bool {
        return switch (self) {
            .present => |_| true,
            .absent => false,
        };
    }
};

pub const GfxMode = enum {
    dots,
    blocks,
};

const MAX_BLEND_STEPS = 4;
const COLOR_DIST_EPS = 16;

pub fn TermGfx(comptime mode: GfxMode) type {
    const cols_scale = 2;
    const rows_scale = switch (mode) {
        .dots => 4,
        .blocks => 3,
    };
    const cell_size = cols_scale * rows_scale;

    return struct {
        const Self = @This();

        allocator: Allocator,
        size: WindowSize,
        bytes_size: WindowSize,
        buffer: []Pixel,
        bytes: ArrayListManged(u8),
        file: File,
        mode: GfxMode,
        last_render_time: u64,
        text: bool,

        pub fn init(allocator: Allocator, win_size: ?WindowSize) !Self {
            var text = true;

            const bytes_size = win_size orelse size: {
                text = false;
                try term.enterRaw();
                break :size try term.getSize();
            };

            const size = WindowSize { .rows = bytes_size.rows * rows_scale, .cols = bytes_size.cols * cols_scale };
            const buffer = try allocator.alloc(Pixel, size.rows * size.cols);
            @memset(buffer, Pixel.absent);

            return Self {
                .allocator = allocator,
                .size = size,
                .bytes_size = bytes_size,
                .buffer = buffer,
                .bytes = .init(allocator),
                .file = std.fs.File.stdout(),
                .mode = mode,
                .last_render_time = 0,
                .text = text,
            };
        }

        pub fn deinit(self: *Self) void {
            self.allocator.free(self.buffer);
            self.bytes.deinit();
            if (!self.text) term.leaveRaw();
        }

        fn index(self: *Self, row: usize, col: usize) *Pixel {
            return &self.buffer[row * self.size.cols + col];
        }

        fn indexPresent(self: *Self, row: usize, col: usize) u1 {
            return @intFromBool(self.buffer[row * self.size.cols + col].isPresent());
        }

        fn getAvgColor(self: *Self, row: usize, col: usize) Color {
            var total_r: u32 = 0;
            var total_g: u32 = 0;
            var total_b: u32 = 0;
            var count: u32 = 0;

            for (0..rows_scale) |r_off| {
                for (0..cols_scale) |c_off| {
                    switch (self.index(row * rows_scale + r_off, col * cols_scale + c_off).*) {
                        .present => |color| {
                            total_r += color.r;
                            total_g += color.g;
                            total_b += color.b;
                            count += 1;
                        },

                        .absent => {},
                    }
                }
            }

            if (count != 0) {
                return Color { .r = @intCast(total_r / count), .g = @intCast(total_g / count), .b = @intCast(total_b / count) };
            }
            else {
                return Color { .r = 0, .g = 0, .b = 0 };
            }
        }

        fn two_means_step(colors: []Color, mean_a: *Color, mean_b: *Color) bool {
            const Cluster = struct {
                r: u16 = 0,
                g: u16 = 0,
                b: u16 = 0,
                count: u16 = 0,

                fn update(self: *@This(), color: Color) void {
                    self.r += color.r;
                    self.g += color.g;
                    self.b += color.b;
                    self.count += 1;
                }

                fn updatedMean(self: *@This(), old: Color) Color {
                    return if (self.count != 0)
                        Color { .r = @intCast(self.r / self.count),
                                .g = @intCast(self.g / self.count),
                                .b = @intCast(self.b / self.count) }
                    else
                        old;
                }
            };

            var cluster_a = Cluster {};
            var cluster_b = Cluster {};

            for (colors) |color| {
                if (color.distanceSq(mean_a.*) < color.distanceSq(mean_b.*)) {
                    cluster_a.update(color);
                }
                else {
                    cluster_b.update(color);
                }
            }

            const new_mean_a = cluster_a.updatedMean(mean_a.*);
            const new_mean_b = cluster_b.updatedMean(mean_b.*);
            const result = new_mean_a.distanceSq(mean_a.*) <= COLOR_DIST_EPS and new_mean_b.distanceSq(mean_b.*) <= COLOR_DIST_EPS;

            mean_a.* = new_mean_a;
            mean_b.* = new_mean_b;

            return result;
        }

        fn two_means_cluster(colors: []Color, mean_a: *Color, mean_b: *Color) usize {
            for (0..MAX_BLEND_STEPS) |_| {
                if (Self.two_means_step(colors, mean_a, mean_b)) {
                    break;
                }
            }

            var cost: usize = 0;
            for (colors) |color| {
                cost += @min(color.distanceSq(mean_a.*), color.distanceSq(mean_b.*));
            }

            return cost;
        }

        fn blend(self: *Self, row: usize, col: usize) !void {
            const Position = struct {
                r: usize,
                c: usize,
            };

            var colors_buf: [cell_size]Color = undefined;
            var colors = std.ArrayList(Color).initBuffer(&colors_buf);

            for (0..rows_scale) |r_off| {
                for (0..cols_scale) |c_off| {
                    try switch (self.index(row * rows_scale + r_off, col * cols_scale + c_off).*) {
                        .present => |color| colors.appendBounded(color),
                        .absent => colors.appendBounded(Color { .r = 0, .g = 0, .b = 0 }),
                    };
                }
            }

            var min_cost = -%@as(usize, 1);
            var mean_a: Color = undefined;
            var mean_b: Color = undefined;

            outer: for (0..colors.items.len) |i| {
                for (i + 1 .. colors.items.len) |j| {
                    var mean_a_i = colors.items[i];
                    var mean_b_i = colors.items[j];
                    const cost = Self.two_means_cluster(colors.items, &mean_a_i, &mean_b_i);

                    if (cost < min_cost) {
                        min_cost = cost;
                        mean_a = mean_a_i;
                        mean_b = mean_b_i;
                    }

                    if (cost < COLOR_DIST_EPS * cell_size) {
                        break :outer;
                    }
                }
            }

            var a_buffer: [cell_size]Position = undefined;
            var b_buffer: [cell_size]Position = undefined;
            var a_pixels = std.ArrayList(Position).initBuffer(&a_buffer);
            var b_pixels = std.ArrayList(Position).initBuffer(&b_buffer);

            for (colors.items, 0..) |color, i| {
                const r_off = i / cols_scale;
                const c_off = i % cols_scale;

                if (color.distanceSq(mean_a) < color.distanceSq(mean_b)) {
                    try a_pixels.appendBounded(Position { .r = r_off, .c = c_off });
                }
                else {
                    try b_pixels.appendBounded(Position { .r = r_off, .c = c_off });
                }
            }

            for (a_pixels.items) |pos| {
                self.index(row * rows_scale + pos.r, col * cols_scale + pos.c).* = Pixel { .present = mean_a };
            }

            for (b_pixels.items) |pos| {
                self.index(row * rows_scale + pos.r, col * cols_scale + pos.c).* = Pixel.absent;
            }

            try self.bytes.appendSlice(&ansi.rgb(mean_a.r, mean_a.g, mean_a.b, ansi.Element.fg));
            try self.bytes.appendSlice(&ansi.rgb(mean_b.r, mean_b.g, mean_b.b, ansi.Element.bg));
        }

        pub fn render(self: *Self) !void {
            self.bytes.clearRetainingCapacity();

            const start = try Instant.now();

            for (0..self.bytes_size.rows) |row| {
                for (0..self.bytes_size.cols) |col| {
                    var sprite: u21 = undefined;
                    switch (mode) {
                        .dots => {
                            if (!self.text) {
                                const color = self.getAvgColor(row, col);
                                try self.bytes.appendSlice(&ansi.rgb(color.r, color.g, color.b, ansi.Element.fg));
                            }

                            sprite = getDots(self.indexPresent(row * rows_scale + 0, col * cols_scale + 0),
                                             self.indexPresent(row * rows_scale + 0, col * cols_scale + 1),
                                             self.indexPresent(row * rows_scale + 1, col * cols_scale + 0),
                                             self.indexPresent(row * rows_scale + 1, col * cols_scale + 1),
                                             self.indexPresent(row * rows_scale + 2, col * cols_scale + 0),
                                             self.indexPresent(row * rows_scale + 2, col * cols_scale + 1),
                                             self.indexPresent(row * rows_scale + 3, col * cols_scale + 0),
                                             self.indexPresent(row * rows_scale + 3, col * cols_scale + 1));
                        },

                        .blocks => {
                            if (!self.text) {
                                try self.blend(row, col);
                            }

                            sprite = getBlocks(self.indexPresent(row * rows_scale + 0, col * cols_scale + 0),
                                               self.indexPresent(row * rows_scale + 0, col * cols_scale + 1),
                                               self.indexPresent(row * rows_scale + 1, col * cols_scale + 0),
                                               self.indexPresent(row * rows_scale + 1, col * cols_scale + 1),
                                               self.indexPresent(row * rows_scale + 2, col * cols_scale + 0),
                                               self.indexPresent(row * rows_scale + 2, col * cols_scale + 1));
                        },
                    }
                    _ = try std.unicode.utf8Encode(sprite, try self.bytes.addManyAsSlice(try std.unicode.utf8CodepointSequenceLength(sprite)));
                }

                if (self.text) {
                    try self.bytes.append('\n');
                }
            }

            const end = try Instant.now();
            self.last_render_time = end.since(start) / std.time.ns_per_ms;

            if (!self.text) {
                try self.file.writeAll(ansi.MOVE_CURSOR_TO_HOME);
            }

            try self.file.writeAll(self.bytes.items);
        }
    };
}
