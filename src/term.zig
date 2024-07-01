const std = @import("std");
const ansi = @import("ansi.zig");
const c = @import("c.zig");

const TermAttrs = c.termios;
const WinSize = c.winsize;

const Error = error {
    TermError,
};

var oldAttrs: TermAttrs = undefined;
var in_alt_buf: bool = false;

fn sigintHandler(_: c_int) callconv(.C) void {
    leave_raw();
    std.process.exit(130);
}

pub fn enter_raw(alt_buf: bool) !void {
    const file = std.io.getStdOut();
    var attrs: TermAttrs = undefined;
    try toError(c.tcgetattr(c.STDIN_FILENO, &attrs));
    oldAttrs = attrs;
    c.cfmakeraw(&attrs);
    attrs.c_lflag |= c.ISIG;
    _ = c.signal(c.SIGINT, sigintHandler);
    try toError(c.tcsetattr(c.STDIN_FILENO, 0, &attrs));
    try file.writeAll(ansi.HIDE_CURSOR);

    if (alt_buf) {
        try file.writeAll(ansi.ENTER_ALTERNATE_BUFFER);
        in_alt_buf = true;
    }
}

pub fn leave_raw() void {
    const file = std.io.getStdOut();
    file.writeAll(ansi.SHOW_CURSOR) catch {};
    if (in_alt_buf) file.writeAll(ansi.LEAVE_ALTERNATE_BUFFER) catch {};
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
