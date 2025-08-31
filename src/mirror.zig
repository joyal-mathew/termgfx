const std = @import("std");
const xlib = @import("clib.zig").clib;
const termgfx = @import("termgfx");

const logger = termgfx.logger;

const Timer = @import("timer.zig").Timer;
const File = std.fs.File;

const FPS = 24;
const CROSSHAIR = 34;

extern "c" fn XDestroyImage(ptr: *xlib.XImage) void;

fn timerLog(timer: *anyopaque, delta: u64) !void {
    _ = timer;
    try logger.log("[FPS]\t{}", .{std.time.ns_per_s / delta});
}

pub fn ScreenMirror(comptime Term: type) type {
    return struct {
        const Self = @This();

        term: *Term,
        timer: Timer(timerLog),
        display: *xlib.Display,
        window: xlib.Window,

        pub fn init(term: *Term) !Self {
            const display = xlib.XOpenDisplay(null) orelse return error.XError;
            const cursor = xlib.XCreateFontCursor(display, CROSSHAIR);

            if (xlib.XGrabPointer(display, xlib.DefaultRootWindow(display), xlib.False,
                               xlib.ButtonPressMask, xlib.GrabModeSync, xlib.GrabModeAsync,
                               xlib.None, cursor, xlib.CurrentTime) != xlib.GrabSuccess)
                return error.XError;
            defer _ = xlib.XUngrabPointer(display, xlib.CurrentTime);
            defer _ = xlib.XFreeCursor(display, cursor);

            var event: xlib.XEvent = undefined;
            var target: xlib.Window = xlib.None;

            while (target == xlib.None) {
                _ = xlib.XAllowEvents(display, xlib.SyncPointer, xlib.CurrentTime);
                _ = xlib.XWindowEvent(display, xlib.DefaultRootWindow(display), xlib.ButtonPressMask, &event);

                if (event.type == xlib.ButtonPress) {
                    target = event.xbutton.subwindow;
                    if (target == xlib.None)
                        target = xlib.DefaultRootWindow(display);
                }
            }

            return .{
                .term = term,
                .timer = .init(FPS),
                .display = display,
                .window = target,
            };
        }

        pub fn deinit(self: Self) void {
            _ = xlib.XCloseDisplay(self.display);
        }

        pub fn run(self: *Self) !void {
            try self.timer.begin();

            while (true) {
                try self.term.render();

                var attrs: xlib.XWindowAttributes = undefined;
                _ = xlib.XGetWindowAttributes(self.display, self.window, &attrs);

                const image = xlib.XGetImage(self.display, self.window,
                                             0, 0, @intCast(attrs.width), @intCast(attrs.height),
                                             xlib.AllPlanes, xlib.ZPixmap) orelse return error.XError;
                defer XDestroyImage(image);
                const bytes_per_pixel = try std.math.divExact(usize, @intCast(image.*.bits_per_pixel), 8);
                const width: usize = @intCast(attrs.width);
                const height: usize = @intCast(attrs.height);

                for (0..self.term.size.cols) |x| {
                    for (0..self.term.size.rows) |y| {
                        const ix = x * width / self.term.size.cols;
                        const iy = y * height / self.term.size.rows;

                        const index = (ix + iy * width) * bytes_per_pixel;

                        const b = image.*.data[index + 0];
                        const g = image.*.data[index + 1];
                        const r = image.*.data[index + 2];

                        self.term.buffer[x + y * self.term.size.cols] = termgfx.Pixel { .present = termgfx.Color { .r = r, .g = g, .b = b } };
                    }
                }

                try self.timer.clock();
            }
        }
    };
}
