const std = @import("std");

const File = std.fs.File;
const BufferedWriter = std.io.BufferedWriter;

const Logger = struct {
    file: File,
    writer: BufferedWriter(4096, File.Writer),
};

var logger: ?Logger = null;

pub fn open(filepath: []const u8) !void {
    const file = try std.fs.cwd().createFile(filepath, File.CreateFlags {});
    logger = Logger {
        .file = file,
        .writer = std.io.bufferedWriter(file.writer()),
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
    try std.fmt.format(get_logger().writer.writer(), fmt ++ "\n", args);
}

pub fn flush() !void {
    try get_logger().writer.flush();
}
