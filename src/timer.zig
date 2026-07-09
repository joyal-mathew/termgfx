const std = @import("std");

pub fn Timer(f: anytype) type {
    return struct {
        const Self = @This();

        start: std.Io.Timestamp,
        ns_per_frame: i96,

        pub fn init(fps: u32) Self {
            return .{
                .start = undefined,
                .ns_per_frame = std.time.ns_per_s / fps,
            };
        }

        pub fn begin(self: *Self, io: std.Io) !void {
            self.start = .now(io, .boot);
        }

        pub fn clock(self: *Self, io: std.Io) !void {
            while (true) {
                const end = std.Io.Timestamp.now(io, .boot);
                const delta = self.start.durationTo(end).nanoseconds;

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

                try std.Io.sleep(io, .fromNanoseconds(@divTrunc(self.ns_per_frame - delta, 2)), .boot);
            }
        }
    };
}
