const std = @import("std");
const xlib = @import("clib");
const termgfx = @import("termgfx");
const render = @import("render.zig");

const Timer = termgfx.timer.Timer;
const File = std.fs.File;

const FPS = 24;
const CROSSHAIR = 34;

extern "c" fn XDestroyImage(ptr: *xlib.XImage) void;

fn timerLog(timer: *anyopaque, delta: i96) !void {
    _ = timer;
    std.log.info("[FPS]\t{}", .{@divTrunc(std.time.ns_per_s, delta)});
}

pub fn ScreenMirror(comptime Term: type, comptime Renderer: type) type {
    return struct {
        const Self = @This();

        term: *Term,
        renderer: Renderer,
        timer: Timer(timerLog),
        display: *xlib.Display,
        window: xlib.Window,
        screen_data: []u8,
        io: std.Io,

        pub fn init(io: std.Io, term: *Term, renderer: Renderer) !Self {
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
                .io = io,
                .term = term,
                .renderer = renderer,
                .timer = .init(FPS),
                .display = display,
                .window = target,
                .screen_data = try term.allocator.alloc(u8, 0),
            };
        }

        pub fn deinit(self: Self) void {
            _ = xlib.XCloseDisplay(self.display);
        }

        pub fn run(self: *Self) !void {
            try self.timer.begin(self.io);

            while (true) {
                var attrs: xlib.XWindowAttributes = undefined;
                _ = xlib.XGetWindowAttributes(self.display, self.window, &attrs);

                const image = xlib.XGetImage(self.display, self.window,
                                             0, 0, @intCast(attrs.width), @intCast(attrs.height),
                                             xlib.AllPlanes, xlib.ZPixmap) orelse return error.XError;
                defer XDestroyImage(image);
                const bytes_per_pixel = try std.math.divExact(usize, @intCast(image.*.bits_per_pixel), 8);
                const width: usize = @intCast(attrs.width);
                const height: usize = @intCast(attrs.height);

                var skewed_width: usize = width;
                var skewed_height: usize = height;

                if (self.term.mode == termgfx.GfxMode.blocks) {
                    skewed_width *= 3;
                    skewed_height *= 2;
                }

                const image_size = render.getScaledImgSize(skewed_width, skewed_height, self.term.size.cols, self.term.size.rows);
                const image_byte_size = image_size.width * image_size.height * 3;

                if (self.screen_data.len < image_byte_size)
                    self.screen_data = try self.term.allocator.realloc(self.screen_data, image_byte_size);

                for (0..image_size.width) |x| {
                    for (0..image_size.height) |y| {
                        const ix = x * width / image_size.width;
                        const iy = y * height / image_size.height;

                        const i = (ix + iy * width) * bytes_per_pixel;
                        const j = (x + y * image_size.width) * 3;

                        self.screen_data[j + 0] = image.*.data[i + 2];
                        self.screen_data[j + 1] = image.*.data[i + 1];
                        self.screen_data[j + 2] = image.*.data[i + 0];
                    }
                }

                try self.renderer.render(self.term, image_size, self.screen_data.ptr);
                try self.term.render();
                try self.timer.clock(self.io);
            }
        }
    };
}
