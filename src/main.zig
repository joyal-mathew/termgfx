const std = @import("std");
const clap = @import("clap");
const termgfx = @import("termgfx");
const gol = @import("gol.zig");
const media = @import("media.zig");
const mirror = @import("mirror.zig");
const render = @import("render.zig");

const signal = termgfx.signal;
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
const help_message =
    \\-h, --help               Display this help and exit.
    \\-t, --text               Render as raw text with dimensions
    \\    -r, --rows <u16>     Rows for text render
    \\    -c, --cols <u16>     Cols for text render
    \\-l, --log <str>          Path to log file (default 'log.txt')
    \\<str>...
    \\
;

var logFile: ?std.Io.File = null;
pub fn logFn(
    comptime level: std.log.Level,
    comptime scope: @EnumLiteral(),
    comptime format: []const u8,
    args: anytype,
) void {
    const file = logFile.?;
    const io = std.Options.debug_io;
    const prev = io.swapCancelProtection(.blocked);
    defer _ = io.swapCancelProtection(prev);
    var writer = file.writer(io, &.{});
    const terminal: std.Io.Terminal = .{
        .writer = &writer.interface,
        .mode = std.Io.Terminal.Mode.detect(io, file, false, false) catch .no_color,
    };
    return std.log.defaultLogFileTerminal(level, scope, format, args, terminal) catch @panic("Log Failure");
}

fn makeOptions() std.Options {
    var options: std.Options = .{};
    options.logFn = logFn;
    return options;
}

pub const std_options = makeOptions();

pub fn main(init: std.process.Init) !void {
    const parser = comptime clap.parseParamsComptime(help_message);

    var diag = clap.Diagnostic{};
    var args = clap.parse(clap.Help, &parser, clap.parsers.default, init.minimal.args, .{
        .diagnostic = &diag,
        .allocator = init.gpa,
    }) catch |err| {
        try diag.reportToFile(init.io, .stderr(), err);
        return err;
    };
    defer args.deinit();

    if (args.args.help != 0) {
        try std.Io.File.stdout().writeStreamingAll(init.io, help_message);
        return;
    }

    logFile = try std.Io.Dir.cwd().createFile(init.io, args.args.log orelse "log.txt", .{});

    const cmd = get([]const u8, args.positionals[0], 0) orelse return Error.NoCommand;
    var win_size: ?WindowSize = null;

    if (args.args.text != 0) {
        win_size = WindowSize {
            .rows = args.args.rows orelse return Error.NoRows,
            .cols = args.args.cols orelse return Error.NoCols,
        };
    }

    if (std.mem.eql(u8, cmd, "gol")) {
        var term = try TermGfx(termgfx.GfxMode.dots).init(std.heap.c_allocator, init.io, win_size);
        defer term.deinit();

        try gol.run(&term, get([]const u8, args.positionals[0], 1));
    }
    else if (std.mem.eql(u8, cmd, "mirror")) {
        var term = try TermGfx(termgfx.GfxMode.blocks).init(std.heap.c_allocator, init.io, win_size);
        defer term.deinit();

        var screen_mirror = try ScreenMirror(@TypeOf(term), render.Image).init(init.io, &term, .{});
        defer screen_mirror.deinit();

        try screen_mirror.run();
    }
    else if (std.mem.eql(u8, cmd, "media")) {
        var term = try TermGfx(termgfx.GfxMode.blocks).init(std.heap.c_allocator, init.io, win_size);
        defer term.deinit();

        const img = get([]const u8, args.positionals[0], 1) orelse return Error.NoImage;
        const img_path = try std.heap.c_allocator.dupeZ(u8, img);
        defer std.heap.c_allocator.free(img_path);
        var player = try MediaPlayer(@TypeOf(term), render.Image).init(init.io, &term, .{}, img_path);
        defer player.deinit();

        try player.run();
    }
    else if (std.mem.eql(u8, cmd, "edges")) {
        var term = try TermGfx(termgfx.GfxMode.dots).init(std.heap.c_allocator, init.io, win_size);
        defer term.deinit();

        const img = get([]const u8, args.positionals[0], 1) orelse return Error.NoImage;
        const threshold = if (get([]const u8, args.positionals[0], 2)) |raw| try std.fmt.parseInt(i16, raw, 10) else DEFAULT_THRESHOLD;
        var player = try MediaPlayer(@TypeOf(term), render.Edges).init(init.io, &term, render.Edges.init(threshold), try std.heap.c_allocator.dupeZ(u8, img));
        defer player.deinit();

        try player.run();
    }
    else if (std.mem.eql(u8, cmd, "dither")) {
        var term = try TermGfx(termgfx.GfxMode.dots).init(std.heap.c_allocator, init.io, win_size);
        defer term.deinit();

        const img = get([]const u8, args.positionals[0], 1) orelse return Error.NoImage;
        var player = try MediaPlayer(@TypeOf(term), render.Dither).init(init.io, &term, render.Dither.init(std.heap.c_allocator), try std.heap.c_allocator.dupeZ(u8, img));
        defer player.deinit();

        try player.run();
    }
    else {
        return Error.UnknownCommand;
    }
}
