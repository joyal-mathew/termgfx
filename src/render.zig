const std = @import("std");
const root = @import("root.zig");
const media = @import("media.zig");
const logger = @import("logger.zig");

const Allocator = std.mem.Allocator;
const ImageSize = media.ImageSize;
const Pixel = root.Pixel;
const Color = root.Color;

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
