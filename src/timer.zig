const std = @import("std");

const Instant = std.time.Instant;

pub fn Timer(f: anytype) type {
    return struct {
        const Self = @This();

        start: Instant,
        ns_per_frame: u64,

        pub fn init(fps: u32) Self {
            return .{
                .start = undefined,
                .ns_per_frame = std.time.ns_per_s / fps,
            };
        }

        pub fn begin(self: *Self) !void {
            self.start = try Instant.now();
        }

        pub fn clock(self: *Self) !void {
            while (true) {
                const end = try Instant.now();
                const delta = end.since(self.start);

                if (delta >= self.ns_per_frame) {
                    switch (@typeInfo(@TypeOf(f))) {
                        .@"fn" => |ft| if (ft.return_type) |rt| switch (@typeInfo(rt)) {
                            .error_union => try f(self, delta),
                            else => _ = f(self, delta),
                        }
                        else {
                            f(self, delta);
                        },
                        else => {},
                    }

                    self.start = end;
                    break;
                }

                std.Thread.sleep((self.ns_per_frame - delta) / 2);
            }
        }
    };
}
