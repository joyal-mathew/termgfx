const std = @import("std");
const ansi = @import("ansi.zig");
const signal = @import("signal.zig");
const c = @import("c");

const TermAttrs = c.termios;
const WinSize = c.winsize;

const Error = error {
    TermError,
};

var old_attrs: TermAttrs = undefined;

pub fn enterRaw(io: std.Io) !void {
    const file = std.Io.File.stdout();
    var buffer: [4096]u8 = undefined;
    var writer = file.writer(io, &buffer);
    var attrs: TermAttrs = undefined;
    try toError(c.tcgetattr(c.STDIN_FILENO, &attrs));
    old_attrs = attrs;
    c.cfmakeraw(&attrs);
    attrs.c_lflag |= c.ISIG;
    try toError(c.tcsetattr(c.STDIN_FILENO, 0, &attrs));
    try signal.addHandler(leaveRaw);
    try writer.interface.writeAll(ansi.HIDE_CURSOR);
    try writer.interface.writeAll(ansi.ENTER_ALTERNATE_BUFFER);
    try writer.interface.writeAll(ansi.ENABLE_MOUSE);
    try writer.end();
}

pub fn leaveRaw(io: std.Io) void {
    const file = std.Io.File.stdout();
    var buffer: [4096]u8 = undefined;
    var writer = file.writer(io, &buffer);
    writer.interface.writeAll(ansi.SHOW_CURSOR) catch {};
    writer.interface.writeAll(ansi.LEAVE_ALTERNATE_BUFFER) catch {};
    writer.interface.flush() catch {};
    _ = c.tcsetattr(c.STDIN_FILENO, 0, &old_attrs);
}

pub fn getInput(io: std.Io) !void {
    const file = std.Io.File.stdin();
    var poll_fd: std.c.pollfd = .{
        .fd = file.handle,
        .events = std.c.POLL.IN,
        .revents = undefined,
    };

    const result = std.c.poll(@ptrCast(&poll_fd), 1, 0);
    if (result < 0)
        return error.PollError;

    if (result > 0) {
        if (poll_fd.revents & std.c.POLL.IN == 0)
            return error.PollReadError;
        var in_buf: [16 * 1024]u8 = undefined;
        const n = try file.readStreaming(io, &.{&in_buf});
        std.log.info("[IN]\t{s}\n", .{in_buf[0..n]});
    }
}

pub const WindowSize = struct {
    rows: u32,
    cols: u32,
};

fn toError(result: c_int) Error!void {
    if (result != 0) return Error.TermError;
}

pub fn getSize() !WindowSize {
    var size: WinSize = undefined;
    try toError(c.ioctl(c.STDOUT_FILENO, c.TIOCGWINSZ, &size));
    return WindowSize { .rows = size.ws_row, .cols = size.ws_col };
}
