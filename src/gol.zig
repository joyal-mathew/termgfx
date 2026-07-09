const std = @import("std");
const termgfx = @import("termgfx");

const Timer = termgfx.timer.Timer;
const Random = std.Random.DefaultPrng;
const TermGfx = termgfx.TermGfx;
const Color = termgfx.Color;
const Pixel = termgfx.Pixel;

fn rgbFromHue(hue: f64) Color {
    const h = hue / 60.0;
    const integral: u64 = @intFromFloat(h);
    const fractional = h - @as(f64, @floatFromInt(integral));

    const q: u8 = @intFromFloat(255 * (1.0 - fractional));
    const t: u8 = @intFromFloat(255 * (fractional));

    return switch (integral) {
        0 => .{ .r = 255, .g = t, .b = 0 },
        1 => .{ .r = q, .g = 255, .b = 0 },
        2 => .{ .r = 0, .g = 255, .b = t },
        3 => .{ .r = 0, .g = q, .b = 255 },
        4 => .{ .r = t, .g = 0, .b = 255 },
        5 => .{ .r = 255, .g = 0, .b = q },
        else => @panic("unreachable"),
    };
}

fn timerLog(timer: *anyopaque, delta: i96) void {
    _ = timer;
    std.log.info("[FPS]\t{}", .{@divTrunc(std.time.ns_per_s, delta)});
}

const LifeRule = struct {
    births: [9]bool,
    survives: [9]bool,
    render_mode: enum {
        plain,
        highlight,
        rainbow,
    },

    fn parse(str: []const u8) !LifeRule {
        const i = std.mem.indexOfScalar(u8, str, '/') orelse return error.ParseError;
        var rule: LifeRule = .{
            .births = @splat(false),
            .survives = @splat(false),
            .render_mode = switch (str[0]) {
                'p' => .plain,
                'h' => .highlight,
                'r' => .rainbow,
                else => return error.ParseError,
            },
        };

        for (str[2..i]) |c|
            rule.births[c - '0'] = true;

        for (str[i + 2..]) |c|
            rule.survives[c - '0'] = true;

        return rule;
    }

    fn shouldLive(self: LifeRule, neighbors: u8, state: bool) bool {
        return if (state)
            self.survives[neighbors]
        else
            self.births[neighbors];
    }
};



pub fn run(term: anytype, rule: ?[]const u8) !void {
    const FPS = 24;

    var rng = Random.init(0);

    var gol_a = try term.allocator.alloc(u1, term.buffer.len);
    var gol_b = try term.allocator.alloc(u1, term.buffer.len);
    defer term.allocator.free(gol_a);
    defer term.allocator.free(gol_b);

    const life_rule = try LifeRule.parse(rule orelse "rB3/S23");

    for (gol_a) |*b| 
        b.* = @truncate(rng.next());

    var timer = Timer(timerLog).init(FPS);
    var frame: usize = 0;
    const max_color_param = term.size.rows + term.size.cols;

    try timer.begin(term.io);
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

                const color: Color = switch (life_rule.render_mode) {
                    .plain => .{ .r = 255, .g = 255, .b = 255 },
                    .highlight => if (gol_a[i] != 0)
                        .{ .r = 255, .g = 255, .b = 255 }
                    else
                        .{ .r = 0, .g = 255, .b = 0 },
                    .rainbow => rgbFromHue(@as(f64, @floatFromInt((frame + row + col) % max_color_param)) * 360.0 / @as(f64, @floatFromInt(max_color_param))),
                };

                gol_b[i] = @intFromBool(life_rule.shouldLive(neighbors, gol_a[i] != 0));
                term.buffer[i] = if (gol_b[i] != 0) Pixel { .present = color } else Pixel.absent;
            }
        }

        std.mem.swap([]u1, &gol_a, &gol_b);
        frame += 10;
        try timer.clock(term.io);
    }
}
