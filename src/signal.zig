const std = @import("std");
const c = @import("c.zig").c;

var handler_buf: [8]*const fn() void = undefined;
var handlers: std.ArrayList(*const fn() void) = undefined;
var is_init = false;

fn sigintHandler(_: c_int) callconv(.c) void {
    for (handlers.items) |f| {
        f();
    }

    std.process.exit(130);
}

pub fn init() void {
    _ = c.signal(c.SIGINT, sigintHandler);
    handlers = .initBuffer(&handler_buf);
    is_init = true;
}

pub fn addHandler(f: *const fn() void) !void {
    if (!is_init) return error.SignalUninit;
    try handlers.appendBounded(f);
}
