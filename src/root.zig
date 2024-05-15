const term = @import("term.zig");
const ansi = @import("ansi.zig");
const std = @import("std");

const Allocator = std.mem.Allocator;
const File = std.fs.File;
const WindowSize = term.WindowSize;

fn writeCodepoint(codepoint: u16, bytes: []u8) void {
    bytes[0] = 0b11100010;
    bytes[1] = @intCast(0b10100000 | (codepoint >> 6 & 0b11));
    bytes[2] = @intCast(0b10000000 | (codepoint & 0b110000) | (codepoint & 0xF));
}

fn getSprite(b0: u1, b1: u1, b2: u1, b3: u1, b4: u1, b5: u1, b6: u1, b7: u1) u16 {
    return 0x2800 | @as(u16, b0) << 0 |
                    @as(u16, b1) << 3 |
                    @as(u16, b2) << 1 |
                    @as(u16, b3) << 4 |
                    @as(u16, b4) << 2 |
                    @as(u16, b5) << 5 |
                    @as(u16, b6) << 6 |
                    @as(u16, b7) << 7;
}

pub const TermGfx = struct {
    const Self = @This();

    allocator: Allocator,
    size: WindowSize,
    bytes_size: WindowSize,
    buffer: []u1,
    bytes: []u8,
    file: File,

    pub fn init(allocator: Allocator) !Self {
        const bytes_size = try term.get_size();
        const size = WindowSize { .rows = bytes_size.rows * 4, .cols = bytes_size.cols * 2 };
        try term.enter_raw();

        return Self {
            .allocator = allocator,
            .size = size,
            .bytes_size = bytes_size,
            .buffer = try allocator.alloc(u1, size.rows * size.cols),
            .bytes = try allocator.alloc(u8, bytes_size.rows * bytes_size.cols * 3),
            .file = std.io.getStdOut(),
        };
    }

    pub fn deinit(self: *Self) void {
        self.allocator.free(self.buffer);
        self.allocator.free(self.bytes);
        term.leave_raw();
    }

    fn index(self: *Self, row: usize, col: usize) u1 {
        return self.buffer[row * self.size.cols + col];
    }

    pub fn render(self: *Self) !void {
        for (0..self.bytes_size.rows) |row| {
            for (0..self.bytes_size.cols) |col| {
                const i = row * self.bytes_size.cols + col;
                writeCodepoint(getSprite(self.index(row * 4 + 0, col * 2 + 0),
                                         self.index(row * 4 + 0, col * 2 + 1),
                                         self.index(row * 4 + 1, col * 2 + 0),
                                         self.index(row * 4 + 1, col * 2 + 1),
                                         self.index(row * 4 + 2, col * 2 + 0),
                                         self.index(row * 4 + 2, col * 2 + 1),
                                         self.index(row * 4 + 3, col * 2 + 0),
                                         self.index(row * 4 + 3, col * 2 + 1)), self.bytes[i * 3..]);
            }
        }

        try self.file.writeAll(ansi.MOVE_CURSOR_TO_HOME);
        try self.file.writeAll(self.bytes);
    }
};
