const std = @import("std");
const ansi = @import("ansi.zig");
const c = @import("c.zig").c;

const TermAttrs = c.termios;
const WinSize = c.winsize;

const Error = error {
    TermError,
};

var oldAttrs: TermAttrs = undefined;

fn sigintHandler(_: c_int) callconv(.c) void {
    leave_raw();
    std.process.exit(130);
}

pub fn enter_raw() !void {
    const file = std.fs.File.stdout();
    var buffer: [4096]u8 = undefined;
    var writer = file.writer(&buffer);
    var attrs: TermAttrs = undefined;
    try toError(c.tcgetattr(c.STDIN_FILENO, &attrs));
    oldAttrs = attrs;
    c.cfmakeraw(&attrs);
    attrs.c_lflag |= c.ISIG;
    _ = c.signal(c.SIGINT, sigintHandler);
    try toError(c.tcsetattr(c.STDIN_FILENO, 0, &attrs));
    try writer.interface.writeAll(ansi.HIDE_CURSOR);
    try writer.interface.writeAll(ansi.ENTER_ALTERNATE_BUFFER);
    try writer.interface.flush();
}

pub fn leave_raw() void {
    const file = std.fs.File.stdout();
    var buffer: [4096]u8 = undefined;
    var writer = file.writer(&buffer);
    writer.interface.writeAll(ansi.SHOW_CURSOR) catch {};
    writer.interface.writeAll(ansi.LEAVE_ALTERNATE_BUFFER) catch {};
    writer.interface.flush() catch {};
    _ = c.tcsetattr(c.STDIN_FILENO, 0, &oldAttrs);
}

pub const WindowSize = struct {
    rows: u32,
    cols: u32,
};

fn toError(result: c_int) Error!void {
    if (result != 0) return Error.TermError;
}

pub fn get_size() !WindowSize {
    var size: WinSize = undefined;
    try toError(c.ioctl(c.STDOUT_FILENO, c.TIOCGWINSZ, &size));
    return WindowSize { .rows = size.ws_row, .cols = size.ws_col };
}
