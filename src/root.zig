const term = @import("term.zig");
const ansi = @import("ansi.zig");
const std = @import("std");
const main = @import("main.zig");

const Allocator = std.mem.Allocator;
const ArrayList = std.ArrayList;
const BoundedArray = std.BoundedArray;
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

pub fn TermGfx(comptime mode: GfxMode) type {
    const cols_scale = 2;
    const rows_scale = switch (mode) {
        .dots => 4,
        .blocks => 3,
    };

    return struct {
        const Self = @This();

        allocator: Allocator,
        size: WindowSize,
        bytes_size: WindowSize,
        buffer: []Pixel,
        bytes: ArrayList(u8),
        file: File,

        mean_a: Color = Color { .r = 85, .g = 85, .b = 85 },
        mean_b: Color = Color { .r = 170, .g = 170, .b = 170 },

        do_blend: bool = false,

        pub fn init(allocator: Allocator) !Self {
            const bytes_size = try term.get_size();
            const size = WindowSize { .rows = bytes_size.rows * rows_scale, .cols = bytes_size.cols * cols_scale };
            try term.enter_raw();

            return Self {
                .allocator = allocator,
                .size = size,
                .bytes_size = bytes_size,
                .buffer = try allocator.alloc(Pixel, size.rows * size.cols),
                .bytes = ArrayList(u8).init(allocator),
                .file = std.io.getStdOut(),
            };
        }

        pub fn deinit(self: *Self) void {
            self.allocator.free(self.buffer);
            self.bytes.deinit();
            term.leave_raw();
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

        fn two_means_step(colors: []Color, mean_a: *Color, mean_b: *Color, threshold: u8) bool {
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
            const result = new_mean_a.distanceSq(mean_a.*) <= threshold and new_mean_b.distanceSq(mean_b.*) <= threshold;

            mean_a.* = new_mean_a;
            mean_b.* = new_mean_b;

            return result;
        }

        fn blend(self: *Self, row: usize, col: usize) !void {
            const Position = struct {
                r: usize,
                c: usize,
            };

            var colors = try BoundedArray(Color, 8).init(0);

            for (0..rows_scale) |r_off| {
                for (0..cols_scale) |c_off| {
                    try switch (self.index(row * rows_scale + r_off, col * cols_scale + c_off).*) {
                        .present => |color| colors.append(color),
                        .absent => colors.append(Color { .r = 0, .g = 0, .b = 0 }),
                    };
                }
            }

            for (0..MAX_BLEND_STEPS) |_| {
                if (Self.two_means_step(colors.slice(), &self.mean_a, &self.mean_b, 16)) {
                    break;
                }
            }

            var a_pixels = try BoundedArray(Position, 8).init(0);
            var b_pixels = try BoundedArray(Position, 8).init(0);

            for (0..rows_scale) |r_off| {
                for (0..cols_scale) |c_off| {
                    const color = switch (self.index(row * rows_scale + r_off, col * cols_scale + c_off).*) {
                        .present => |color| color,
                        .absent => Color { .r = 0, .g = 0, .b = 0 },
                    };

                    if (color.distanceSq(self.mean_a) < color.distanceSq(self.mean_b)) {
                        try a_pixels.append(Position { .r = r_off, .c = c_off });
                    }
                    else {
                        try b_pixels.append(Position { .r = r_off, .c = c_off });
                    }
                }
            }

            var fg_payload: *BoundedArray(Position, 8) = undefined;
            var bg_payload: *BoundedArray(Position, 8) = undefined;
            var fg_color: Color = undefined;
            var bg_color: Color = undefined;

            if (a_pixels.len < b_pixels.len) {
                fg_payload = &a_pixels;
                bg_payload = &b_pixels;
                fg_color = self.mean_a;
                bg_color = self.mean_b;
            }
            else {
                fg_payload = &b_pixels;
                bg_payload = &a_pixels;
                fg_color = self.mean_b;
                bg_color = self.mean_a;
            }

            for (fg_payload.slice()) |pos| {
                self.index(row * rows_scale + pos.r, col * cols_scale + pos.c).* = Pixel { .present = fg_color };
            }

            for (bg_payload.slice()) |pos| {
                self.index(row * rows_scale + pos.r, col * cols_scale + pos.c).* = Pixel.absent;
            }

            try self.bytes.appendSlice(&ansi.rgb(fg_color.r, fg_color.g, fg_color.b, ansi.Element.fg));
            try self.bytes.appendSlice(&ansi.rgb(bg_color.r, bg_color.g, bg_color.b, ansi.Element.bg));
        }

        pub fn render(self: *Self) !void {
            self.bytes.clearRetainingCapacity();

            for (0..self.bytes_size.rows) |row| {
                for (0..self.bytes_size.cols) |col| {
                    var sprite: u21 = undefined;
                    switch (mode) {
                        .dots => {
                            const color = self.getAvgColor(row, col);
                            try self.bytes.appendSlice(&ansi.rgb(color.r, color.g, color.b, ansi.Element.fg));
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
                            try self.blend(row, col);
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
            }

            try self.file.writeAll(ansi.MOVE_CURSOR_TO_HOME);
            try self.file.writeAll(self.bytes.items);
        }
    };
}
