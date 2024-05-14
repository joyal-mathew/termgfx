const std = @import("std");
const root = @import("root.zig");

const Random = std.rand.Xoroshiro128;
const TermGfx = root.TermGfx;

pub fn main() !void {
    var rng = Random.init(0);
    var term = try TermGfx.init(std.heap.page_allocator);
    var alt = try term.allocator.alloc(u1, term.buffer.len);
    defer term.deinit();

    for (term.buffer) |*b| {
        b.* = @truncate(rng.next());
    }

    while (true) {
        try term.render();

        const rows: i32 = @intCast(term.size.rows);
        const cols: i32 = @intCast(term.size.cols);

        for (0..term.size.rows) |row| {
            for (0..term.size.cols) |col| {
                const r: i32 = @intCast(row);
                const c: i32 = @intCast(col);
                const i = row * term.size.cols + col;
                var neighbors: u8 = 0;

                for (0..3) |r_off| {
                    for (0..3) |c_off| {
                        const dr = @as(i32, @intCast(r_off)) - 1;
                        const dc = @as(i32, @intCast(c_off)) - 1;
                        if (dr == 0 and dc == 0) continue;
                        const j = @mod(r + dr, rows) * cols + @mod(c + dc, cols);
                        neighbors += term.buffer[@as(usize, @intCast(j))];
                    }
                }

                alt[i] = @intFromBool(neighbors == 3 or (neighbors == 2 and term.buffer[i] != 0));
            }
        }

        std.mem.swap([]u1, &term.buffer, &alt);
        std.time.sleep(1000000000 / 24);
    }
}
