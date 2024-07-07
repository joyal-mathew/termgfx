const std = @import("std");
const c = @import("c.zig");

const File = std.fs.File;
const BufferedWriter = std.io.BufferedWriter;

const Logger = struct {
    file: File,
    writer: BufferedWriter(4096, File.Writer),
    is_tty: bool,
};

var logger: ?Logger = null;

pub fn open(filepath: []const u8) !void {
    const file = try std.fs.cwd().createFile(filepath, File.CreateFlags {});
    logger = Logger {
        .file = file,
        .writer = std.io.bufferedWriter(file.writer()),
        .is_tty = c.isatty(file.handle) != 0,
    };
}

fn get_logger() *Logger {
    return &(logger orelse @panic("Logger is not open"));
}

pub fn close() void {
    const l = get_logger();
    l.writer.flush() catch {};
    l.file.close();
    logger = null;
}

pub fn log(comptime fmt: []const u8, args: anytype) !void {
    const l = get_logger();
    try std.fmt.format(l.writer.writer(), fmt ++ "\n", args);

    if (l.is_tty) {
        try l.writer.flush();
    }
}

pub fn flush() !void {
    try get_logger().writer.flush();
}
