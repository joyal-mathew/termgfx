const std = @import("std");
const termgfx = @import("termgfx");
const media = @import("media.zig");

const Allocator = std.mem.Allocator;
const ImageSize = media.ImageSize;
const Pixel = termgfx.Pixel;
const Color = termgfx.Color;

pub fn getScaledImgSize(src_w: usize, src_h: usize, dst_w: usize, dst_h: usize) ImageSize {
    const src_aspect_ratio = @as(f64, @floatFromInt(src_w)) / @as(f64, @floatFromInt(src_h));
    const dst_aspect_ratio = @as(f64, @floatFromInt(dst_w)) / @as(f64, @floatFromInt(dst_h));

    var resized_width: usize = undefined;
    var resized_height: usize = undefined;

    if (src_aspect_ratio < dst_aspect_ratio) {
        resized_height = dst_h;
        resized_width = @intFromFloat(@as(f64, @floatFromInt(resized_height)) * src_aspect_ratio);
    }
    else {
        resized_width = dst_w;
        resized_height = @intFromFloat(@as(f64, @floatFromInt(resized_width)) / src_aspect_ratio);
    }

    return ImageSize { .width = resized_width, .height = resized_height };
}

pub const Image = struct {
    const Self = @This();

    pub fn render(self: *Self, term: anytype, image_size: ImageSize, image: [*c]u8) !void {
        _ = self;

        const offset_x = (term.size.cols - image_size.width) / 2;
        const offset_y = (term.size.rows - image_size.height) / 2;

        for (0..image_size.width) |x| {
            for (0..image_size.height) |y| {
                const j = (x + offset_x) + (y + offset_y) * term.size.cols;
                const i = x + y * image_size.width;
                term.buffer[j] = Pixel { .present = Color { .r = image[i * 3], .g = image[i * 3 + 1], .b = image[i * 3 + 2] } };
            }
        }
    }

    pub fn deinit(self: *Self) void {
        _ = self;
    }
};

pub const Edges = struct {
    const Self = @This();

    threshold: i16,

    pub fn init(threshold: i16) Self {
        return Self { .threshold = threshold };
    }

    pub fn deinit(self: *Self) void {
        _ = self;
    }

    pub fn render(self: *Self, term: anytype, image_size: ImageSize, image: [*c]u8) !void {
        const offset_x = (term.size.cols - image_size.width) / 2;
        const offset_y = (term.size.rows - image_size.height) / 2;

        for (0..image_size.width) |x| {
            for (0..image_size.height) |y| {
                var r_value: i16 = 0;
                var g_value: i16 = 0;
                var b_value: i16 = 0;
                var count: i16 = 0;

                for (0..3) |dx| {
                    for (0..3) |dy| {
                        if (dx == 0 and dy == 0) {
                            continue;
                        }

                        const tx = @as(isize, @intCast(x)) + @as(isize, @intCast(dx)) - 1;
                        const ty = @as(isize, @intCast(y)) + @as(isize, @intCast(dy)) - 1;

                        if (tx >= 0 and tx < image_size.width and ty >= 0 and ty < image_size.height) {
                            const i = tx + ty * @as(isize, @intCast(image_size.width));
                            r_value -= @as(i16, @intCast(image[@as(usize, @intCast(i)) * 3 + 0]));
                            g_value -= @as(i16, @intCast(image[@as(usize, @intCast(i)) * 3 + 1]));
                            b_value -= @as(i16, @intCast(image[@as(usize, @intCast(i)) * 3 + 2]));
                            count += 1;
                        }
                    }
                }

                const i = x + y * image_size.width;
                const j = (x + offset_x) + (y + offset_y) * term.size.cols;

                r_value += @as(i16, image[i * 3 + 0]) * count;
                g_value += @as(i16, image[i * 3 + 1]) * count;
                b_value += @as(i16, image[i * 3 + 2]) * count;

                if (r_value > self.threshold or g_value > self.threshold or b_value > self.threshold) {
                    term.buffer[j] = Pixel { .present = Color { .r = image[i * 3], .g = image[i * 3 + 1], .b = image[i * 3 + 2] } };
                }
                else {
                    term.buffer[j] = Pixel.absent;
                }
            }
        }
    }
};

pub const Dither = struct {
    const Self = @This();

    err: ?[]i16,
    allocator: Allocator,

    pub fn init(allocator: Allocator) Self {
        return Self { .err = null, .allocator = allocator };
    }

    pub fn deinit(self: *Self) void {
        if (self.err) |err| {
            self.allocator.free(err);
        }
    }

    pub fn render(self: *Self, term: anytype, image_size: ImageSize, image: [*c]u8) !void {
        const length = image_size.width * image_size.height;
        var err = self.err orelse try self.allocator.alloc(i16, length);

        const offset_x = (term.size.cols - image_size.width) / 2;
        const offset_y = (term.size.rows - image_size.height) / 2;

        if (err.len < length) {
            err = try self.allocator.realloc(err, length);
        }

        self.err = err;
        @memset(err, 0);

        for (0..length) |i| {
            const r: u16 = image[3 * i + 0];
            const g: u16 = image[3 * i + 1];
            const b: u16 = image[3 * i + 2];

            image[3 * i] = @truncate((r + g + b) / 3);
        }

        for (0..image_size.width) |x| {
            for (0..image_size.height) |y| {
                const j = (x + offset_x) + (y + offset_y) * term.size.cols;
                const i = x + y * image_size.width;
                const value = @as(i16, image[i * 3]) + err[i];

                var e: i16 = undefined;

                if (255 - value < value) {
                    e = value - 255;
                    term.buffer[j] = Pixel { .present = Color { .r = 255, .g = 255, .b = 255 } };
                }
                else {
                    e = value;
                    term.buffer[j] = Pixel.absent;
                }

                const factor = @divTrunc(e, 16);

                if (x < image_size.width - 1) {
                    err[x + 1 + y * image_size.width] += 7 * factor;
                }
                if (y < image_size.height - 1) {
                    err[x + (y + 1) * image_size.width] += 5 * factor;
                }
                if (y < image_size.height - 1 and x < image_size.width - 1) {
                    err[x + 1 + (y + 1) * image_size.width] += 1 * factor;
                }
                if (y < image_size.height - 1 and x > 0) {
                    err[x - 1 + (y + 1) * image_size.width] += 3 * factor;
                }
            }
        }
    }
};
