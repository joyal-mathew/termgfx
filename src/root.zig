const term = @import("term.zig");
const ansi = @import("ansi.zig");
const std = @import("std");

const Allocator = std.mem.Allocator;
const File = std.fs.File;
const WindowSize = term.WindowSize;

pub const TermGfx = struct {
    const Self = @This();

    allocator: Allocator,
    size: WindowSize,
    buffer: []u1,
    bytes: []u8,
    file: File,

    pub fn init(allocator: Allocator) !Self {
        const size = try term.get_size();
        try term.enter_raw();

        return Self {
            .allocator = allocator,
            .size = size,
            .buffer = try allocator.alloc(u1, size.rows * size.cols),
            .bytes = try allocator.alloc(u8, size.rows * size.cols),
            .file = std.io.getStdOut(),
        };
    }

    pub fn deinit(self: *Self) void {
        self.allocator.free(self.buffer);
        term.leave_raw();
    }

    pub fn render(self: *Self) !void {
        for (self.buffer, 0..) |b, i| {
            self.bytes[i] = if (b != 0) '#' else ' ';
        }

        try self.file.writeAll(ansi.MOVE_CURSOR_TO_HOME);
        try self.file.writeAll(self.bytes);
    }
};
