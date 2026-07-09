const std = @import("std");
const c = @import("c");

const Handler = *const fn(std.Io) void;

var buffer: [8]Handler = undefined;
var state: ?struct {
    handlers: std.ArrayList(Handler),
    io: std.Io,
} = null;

fn sigintHandler(_: c_int) callconv(.c) void {
    const state_unwrap = state.?;
    for (state_unwrap.handlers.items) |f| 
        f(state_unwrap.io);
    
    std.process.exit(130);
}

pub fn init(io: std.Io) void {
    _ = c.signal(c.SIGINT, sigintHandler);
    state = .{
        .handlers = .initBuffer(&buffer),
        .io = io,
    };
}

pub fn addHandler(f: Handler) !void {
    try state.?.handlers.appendBounded(f);
}
