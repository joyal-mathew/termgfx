const std = @import("std");
const root = @import("root.zig");

const Logger = @import("Logger.zig");

const Random = std.rand.Xoroshiro128;
const Instant = std.time.Instant;
const TermGfx = root.TermGfx;
const Color = root.Color;
const Pixel = root.Pixel;

fn rgbFromHue(hue: f64) Color {
    const h = hue / 60.0;
    const integral: u64 = @intFromFloat(h);
    const fractional = h - @as(f64, @floatFromInt(integral));

    const q: u8 = @intFromFloat(255 * (1.0 - fractional));
    const t: u8 = @intFromFloat(255 * (fractional));

    return switch (integral) {
        0 => Color { .r = 255, .g = t, .b = 0 },
        1 => Color { .r = q, .g = 255, .b = 0 },
        2 => Color { .r = 0, .g = 255, .b = t },
        3 => Color { .r = 0, .g = q, .b = 255 },
        4 => Color { .r = t, .g = 0, .b = 255 },
        5 => Color { .r = 255, .g = 0, .b = q },
        else => @panic("unreachable"),
    };
}

pub fn run(term: anytype, logger: *Logger) !void {
    const FPS = 24;
    const NS_PER_FRAME = std.time.ns_per_s / FPS;

    var rng = Random.init(0);

    var gol_a = try term.allocator.alloc(u1, term.buffer.len);
    var gol_b = try term.allocator.alloc(u1, term.buffer.len);
    defer term.allocator.free(gol_a);
    defer term.allocator.free(gol_b);

    for (gol_a) |*b| {
        b.* = @truncate(rng.next());
    }

    var start = try Instant.now();
    var frame: usize = 0;
    const max_color_param = term.size.rows + term.size.cols;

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
                        neighbors += gol_a[@as(usize, @intCast(j))];
                    }
                }

                const color = rgbFromHue(@as(f64, @floatFromInt((frame + row + col) % max_color_param)) * 360.0 / @as(f64, @floatFromInt(max_color_param)));
                gol_b[i] = @intFromBool(neighbors == 3 or (neighbors == 2 and gol_a[i] != 0));
                term.buffer[i] = if (gol_b[i] != 0) Pixel { .present = color } else Pixel.absent;
            }
        }

        std.mem.swap([]u1, &gol_a, &gol_b);
        frame += 10;

        while (true) {
            const end = try Instant.now();
            const delta = end.since(start);

            if (delta >= NS_PER_FRAME) {
                try logger.log("[FPS]\t{}", .{std.time.ns_per_s / delta});
                start = end;
                break;
            }

            std.time.sleep(std.time.ns_per_us);
        }
    }
}
