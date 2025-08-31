const std = @import("std");
const clap = @import("clap");
const termgfx = @import("termgfx");
const gol = @import("gol.zig");
const media = @import("media.zig");
const mirror = @import("mirror.zig");
const render = @import("render.zig");

const signal = termgfx.signal;
const logger = termgfx.logger;
const WindowSize = termgfx.term.WindowSize;

const ScreenMirror = mirror.ScreenMirror;
const MediaPlayer = media.MediaPlayer;
const TermGfx = termgfx.TermGfx;
const Pixel = termgfx.Pixel;
const Color = termgfx.Color;

const Error = error {
    NoCommand,
    UnknownCommand,
    NoRows,
    NoCols,
    NoImage,
};

fn get(comptime T: type, slice: []const T, index: usize) ?T {
    return if (index < slice.len) slice[index] else null;
}

const DEFAULT_THRESHOLD: i16 = 100;
const HELP_MESSAGE =
    \\-h, --help               Display this help and exit.
    \\-t, --text               Render as raw text with dimensions
    \\    -r, --rows <u16>     Rows for text render
    \\    -c, --cols <u16>     Cols for text render
    \\-l, --log <str>          Path to log file (default 'log.txt')
    \\<str>...
    \\
;

pub fn main() !void {
    const parser = comptime clap.parseParamsComptime(HELP_MESSAGE);

    var diag = clap.Diagnostic{};
    var args = clap.parse(clap.Help, &parser, clap.parsers.default, .{
        .diagnostic = &diag,
        .allocator = std.heap.c_allocator,
    }) catch |err| {
        try diag.reportToFile(.stderr(), err);
        return err;
    };
    defer args.deinit();

    const stdout = std.fs.File.stdout();
    var stdout_buffer: [4096]u8 = undefined;
    var stdout_writer = stdout.writer(&stdout_buffer);

    if (args.args.help != 0) {
        try stdout_writer.interface.writeAll(HELP_MESSAGE);
        try stdout_writer.end();
        return;
    }

    signal.init();

    try logger.open(args.args.log orelse "log.txt");
    defer logger.close();

    const cmd = get([]const u8, args.positionals[0], 0) orelse return Error.NoCommand;
    var win_size: ?WindowSize = null;

    if (args.args.text != 0) {
        win_size = WindowSize {
            .rows = args.args.rows orelse return Error.NoRows,
            .cols = args.args.cols orelse return Error.NoCols,
        };
    }

    if (std.mem.eql(u8, cmd, "gol")) {
        var term = try TermGfx(termgfx.GfxMode.dots).init(std.heap.c_allocator, win_size);
        defer term.deinit();

        try gol.run(&term);
    }
    else if (std.mem.eql(u8, cmd, "mirror")) {
        var term = try TermGfx(termgfx.GfxMode.blocks).init(std.heap.c_allocator, win_size);
        defer term.deinit();

        var screen_mirror = try ScreenMirror(@TypeOf(term)).init(&term);
        defer screen_mirror.deinit();

        try screen_mirror.run();
    }
    else if (std.mem.eql(u8, cmd, "media")) {
        var term = try TermGfx(termgfx.GfxMode.blocks).init(std.heap.c_allocator, win_size);
        defer term.deinit();

        const img = get([]const u8, args.positionals[0], 1) orelse return Error.NoImage;
        const img_path = try std.heap.c_allocator.dupeZ(u8, img);
        defer std.heap.c_allocator.free(img_path);
        var player = try MediaPlayer(@TypeOf(term), render.Image).init(&term, .{}, img_path);
        defer player.deinit();

        try player.run();
    }
    else if (std.mem.eql(u8, cmd, "edges")) {
        var term = try TermGfx(termgfx.GfxMode.dots).init(std.heap.c_allocator, win_size);
        defer term.deinit();

        const img = get([]const u8, args.positionals[0], 1) orelse return Error.NoImage;
        const threshold = if (get([]const u8, args.positionals[0], 2)) |raw| try std.fmt.parseInt(i16, raw, 10) else DEFAULT_THRESHOLD;
        var player = try MediaPlayer(@TypeOf(term), render.Edges).init(&term, render.Edges.init(threshold), try std.heap.c_allocator.dupeZ(u8, img));
        defer player.deinit();

        try player.run();
    }
    else if (std.mem.eql(u8, cmd, "dither")) {
        var term = try TermGfx(termgfx.GfxMode.dots).init(std.heap.c_allocator, win_size);
        defer term.deinit();

        const img = get([]const u8, args.positionals[0], 1) orelse return Error.NoImage;
        var player = try MediaPlayer(@TypeOf(term), render.Dither).init(&term, render.Dither.init(std.heap.c_allocator), try std.heap.c_allocator.dupeZ(u8, img));
        defer player.deinit();

        try player.run();
    }
    else {
        return Error.UnknownCommand;
    }
}
