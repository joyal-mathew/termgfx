const ansi = @import("ansi.zig");
const std = @import("std");
const cio = @cImport({
    @cInclude("termios.h");
    @cInclude("unistd.h");
    @cInclude("sys/ioctl.h");
    @cInclude("signal.h");
});

const TermAttrs = cio.termios;
const WinSize = cio.winsize;

const Error = error {
    TermError,
};

var oldAttrs: TermAttrs = undefined;

fn sigintHandler(_: c_int) callconv(.C) void {
    leave_raw();
    std.process.exit(130);
}

pub fn enter_raw() !void {
    const file = std.io.getStdOut();
    var attrs: TermAttrs = undefined;
    try toError(cio.tcgetattr(cio.STDIN_FILENO, &attrs));
    oldAttrs = attrs;
    cio.cfmakeraw(&attrs);
    attrs.c_lflag |= cio.ISIG;
    _ = cio.signal(cio.SIGINT, sigintHandler);
    try toError(cio.tcsetattr(cio.STDIN_FILENO, 0, &attrs));
    try file.writeAll(ansi.ENTER_ALTERNATE_BUFFER);
    try file.writeAll(ansi.HIDE_CURSOR);
}

pub fn leave_raw() void {
    const file = std.io.getStdOut();
    file.writeAll(ansi.SHOW_CURSOR) catch {};
    file.writeAll(ansi.LEAVE_ALTERNATE_BUFFER) catch {};
    _ = cio.tcsetattr(cio.STDIN_FILENO, 0, &oldAttrs);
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
    try toError(cio.ioctl(cio.STDOUT_FILENO, cio.TIOCGWINSZ, &size));
    return WindowSize { .rows = size.ws_row, .cols = size.ws_col };
}
