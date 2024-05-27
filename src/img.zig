const std = @import("std");
const c = @import("c.zig");

const root = @import("root.zig");

const Logger = @import("Logger.zig");

const Instant = std.time.Instant;
const TermGfx = root.TermGfx;
const Pixel = root.Pixel;
const Color = root.Color;

pub const ImageSize = struct {
    width: usize,
    height: usize,
};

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

pub fn drawImgScaled(term: anytype, img: [*c]u8, width: c_int, height: c_int) void {
    const resized = getScaledImgSize(@intCast(width), @intCast(height), term.size.cols, term.size.rows);

    const offset_x = (term.size.cols - resized.width) / 2;
    const offset_y = (term.size.rows - resized.height) / 2;

    const resized_img = c.stbir_resize_uint8_linear(img, width, height, 3 * width, 0, @intCast(resized.width), @intCast(resized.height), @intCast(3 * resized.width), c.STBIR_RGB);
    defer c.free(resized_img);

    for (term.buffer) |*p| {
        p.* = Pixel.absent;
    }

    for (0..resized.width) |x| {
        for (0..resized.height) |y| {
            const i = x + y * resized.width;
            const j = (x + offset_x) + (y + offset_y) * term.size.cols;
            term.buffer[j] = Pixel { .present = Color { .r = resized_img[i * 3], .g = resized_img[i * 3 + 1], .b = resized_img[i * 3 + 2] } };
        }
    }
}

pub fn run(term: anytype, logger: *Logger, imgpath: []const u8) !void {
    var width: c_int = undefined;
    var height: c_int = undefined;
    var channels: c_int = undefined;

    const img = c.stbi_load(imgpath.ptr, &width, &height, &channels, 3);
    try logger.log("[IMG]\t{} x {}", .{width, height});
    drawImgScaled(term, img, width, height);

    const start = try Instant.now();
    try term.render();
    const elapsed = (try Instant.now()).since(start);
    try logger.log("[TIME]\t{} ms", .{elapsed / 1000000});

    c.free(img);

    while (true) {
        std.time.sleep(std.time.ns_per_ms);
    }
}
