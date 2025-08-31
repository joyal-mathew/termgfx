const std = @import("std");
const signal = @import("signal.zig");
const c = @import("c.zig").c;

const File = std.fs.File;

const Logger = struct {
    file: File,

    writer: File.Writer,
    is_tty: bool,
};

var buffer: [4096]u8 = undefined;
var logger: ?Logger = null;

pub fn open(filepath: []const u8) !void {
    const file = try std.fs.cwd().createFile(filepath, File.CreateFlags {});
    try signal.addHandler(close);
    logger = Logger {
        .file = file,
        .writer = file.writer(&buffer),
        .is_tty = c.isatty(file.handle) != 0,
    };
}

fn get_logger() *Logger {
    return &(logger orelse @panic("Logger is not open"));
}

pub fn close() void {
    const l = get_logger();
    l.writer.end() catch @panic("Potential log write failure");
    l.file.close();
    logger = null;
}

pub fn log(comptime fmt: []const u8, args: anytype) !void {
    const l = get_logger();
    try l.writer.interface.print(fmt ++ "\n", args);

    if (l.is_tty) {
        try l.writer.interface.flush();
    }
}

pub fn flush() !void {
    try get_logger().writer.interface.flush();
}
