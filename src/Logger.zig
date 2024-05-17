const std = @import("std");

const File = std.fs.File;

const Self = @This();

file: File,

pub fn init(filepath: []const u8) !Self {
    return Self {
        .file = try std.fs.cwd().createFile(filepath, File.CreateFlags {}),
    };
}

pub fn deinit(self: *Self) void {
    self.file.close();
}

pub fn log(self: *Self, comptime fmt: []const u8, args: anytype) !void {
    try std.fmt.format(self.file.writer(), fmt ++ "\n", args);
}
