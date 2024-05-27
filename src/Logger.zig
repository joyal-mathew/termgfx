const std = @import("std");

const File = std.fs.File;
const BufferedWriter = std.io.BufferedWriter;

const Self = @This();

file: File,
writer: BufferedWriter(4096, File.Writer),

pub fn init(filepath: []const u8) !Self {
    const file = try std.fs.cwd().createFile(filepath, File.CreateFlags {});
    return Self {
        .file = file,
        .writer = std.io.bufferedWriter(file.writer()),
    };
}

pub fn deinit(self: *Self) void {
    self.writer.flush() catch {};
    self.file.close();
}

pub fn log(self: *Self, comptime fmt: []const u8, args: anytype) !void {
    try std.fmt.format(self.writer.writer(), fmt ++ "\n", args);
}

pub fn flush(self: *Self) !void {
    try self.writer.flush();
}
