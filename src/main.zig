const std = @import("std");
const root = @import("root.zig");
const gol = @import("gol.zig");
const img = @import("img.zig");
const vid = @import("vid.zig");

const Logger = @import("Logger.zig");

const TermGfx = root.TermGfx;
const Pixel = root.Pixel;
const Color = root.Color;

const Error = error {
    NoCommand,
    UnknownCommand,
    NoImage,
};

pub fn main() !void {
    var logger = try Logger.init("log.txt");
    defer logger.deinit();

    var args = std.process.args();
    _ = args.skip();
    const cmd = args.next() orelse return Error.NoCommand;
    const arg = args.next();

    if (std.mem.eql(u8, cmd, "gol")) {
        var term = try TermGfx(root.GfxMode.dots).init(std.heap.c_allocator, &logger);
        defer term.deinit();
        errdefer term.deinit();
        try gol.run(&term, &logger);
    }
    else if (std.mem.eql(u8, cmd, "img")) {
        var term = try TermGfx(root.GfxMode.blocks).init(std.heap.c_allocator, &logger);
        defer term.deinit();
        errdefer term.deinit();
        try img.run(&term, &logger, arg orelse return Error.NoImage);
    }
    else if (std.mem.eql(u8, cmd, "vid")) {
        var term = try TermGfx(root.GfxMode.blocks).init(std.heap.c_allocator, &logger);
        defer term.deinit();
        errdefer term.deinit();
        try vid.run(&term, &logger, arg orelse return Error.NoImage);
    }
    else {
        return Error.UnknownCommand;
    }
}
