const std = @import("std");
const root = @import("root.zig");
const gol = @import("gol.zig");
const media = @import("media.zig");

const logger = @import("logger.zig");

const MediaPlayer = media.MediaPlayer;
const TermGfx = root.TermGfx;
const Pixel = root.Pixel;
const Color = root.Color;

const Error = error {
    NoCommand,
    UnknownCommand,
    NoImage,
};

pub fn main() !void {
    try logger.open("log.txt");
    defer logger.close();

    var command: ?[:0]const u8 = null;
    var argument: ?[:0]const u8 = null;
    var alt_buf = true;

    var args = std.process.args();
    _ = args.skip();

    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--no-alt-buf")) {
            alt_buf = false;
        }
        else if (command == null) {
            command = arg;
        }
        else {
            argument = arg;
        }
    }

    const cmd = command orelse return Error.NoCommand;
    const arg = argument;

    if (std.mem.eql(u8, cmd, "gol")) {
        var term = try TermGfx(root.GfxMode.dots).init(std.heap.c_allocator, alt_buf);
        defer term.deinit();

        try gol.run(&term);
    }
    else if (std.mem.eql(u8, cmd, "media")) {
        var term = try TermGfx(root.GfxMode.blocks).init(std.heap.c_allocator, alt_buf);
        defer term.deinit();

        var player = try MediaPlayer(@TypeOf(term), media.drawImage).init(&term, arg orelse return Error.NoImage);
        defer player.deinit();

        try player.run();
    }
    else if (std.mem.eql(u8, cmd, "edges")) {
        var term = try TermGfx(root.GfxMode.dots).init(std.heap.c_allocator, alt_buf);
        defer term.deinit();

        var player = try MediaPlayer(@TypeOf(term), media.drawEdges).init(&term, arg orelse return Error.NoImage);
        defer player.deinit();

        try player.run();
    }
    else {
        return Error.UnknownCommand;
    }
}
