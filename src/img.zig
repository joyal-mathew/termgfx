const std = @import("std");
const c = @import("c.zig");

const root = @import("root.zig");

const Logger = @import("Logger.zig");

const Instant = std.time.Instant;
const TermGfx = root.TermGfx;
const Pixel = root.Pixel;
const Color = root.Color;

pub fn drawImgScaled(term: anytype, img: [*c]u8, width: c_int, height: c_int) void {
    const img_aspect_ratio = @as(f64, @floatFromInt(width)) / @as(f64, @floatFromInt(height));
    const term_aspect_ratio = @as(f64, @floatFromInt(term.size.cols)) / @as(f64, @floatFromInt(term.size.rows));

    var resized_width: u32 = undefined;
    var resized_height: u32 = undefined;

    if (img_aspect_ratio < term_aspect_ratio) {
        resized_height = term.size.rows;
        resized_width = @intFromFloat(@as(f64, @floatFromInt(resized_height)) * img_aspect_ratio);
    }
    else {
        resized_width = term.size.cols;
        resized_height = @intFromFloat(@as(f64, @floatFromInt(resized_width)) / img_aspect_ratio);
    }

    const offset_x = (term.size.cols - resized_width) / 2;
    const offset_y = (term.size.rows - resized_height) / 2;

    const resized = c.stbir_resize_uint8_linear(img, width, height, 3 * width, 0, @intCast(resized_width), @intCast(resized_height), @intCast(3 * resized_width), c.STBIR_RGB);
    defer c.free(resized);

    for (term.buffer) |*p| {
        p.* = Pixel.absent;
    }

    for (0..resized_width) |x| {
        for (0..resized_height) |y| {
            const i = x + y * resized_width;
            const j = (x + offset_x) + (y + offset_y) * term.size.cols;
            term.buffer[j] = Pixel { .present = Color { .r = resized[i * 3], .g = resized[i * 3 + 1], .b = resized[i * 3 + 2] } };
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
        std.time.sleep(std.time.ns_per_s);
    }
}
