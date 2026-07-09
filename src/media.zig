const std = @import("std");
const termgfx = @import("termgfx");
const av = @import("clib");
const render = @import("render.zig");

const Timer = termgfx.timer.Timer;
const Allocator = std.mem.Allocator;
const File = std.fs.File;
const Pixel = termgfx.Pixel;
const Color = termgfx.Color;
const GfxMode = termgfx.GfxMode;

const INBUF_SIZE = 4096;

const Error = error {
    Alloc,
    Error,
};

fn check(result: c_int) !void {
    if (result != 0) return Error.Error;
}

fn checkNeg(result: c_int) !c_int {
    if (result < 0) return Error.Error;
    return result;
}

fn ptrCheck(ptr: anytype) !@TypeOf(ptr) {
    if (ptr == 0) return Error.Alloc;
    return ptr;
}

pub const ImageSize = struct {
    width: usize,
    height: usize,
};

pub fn MediaPlayer(comptime Term: type, comptime Renderer: type) type {
    return struct {
        const Self = @This();

        io: std.Io,
        term: *Term,
        renderer: Renderer,
        timer: Timer(Self.timerLog),
        packet_time: i64 = 0,

        fmt_context: [*c]av.AVFormatContext,
        codec_context: [*c]av.AVCodecContext,
        sws_context: *av.SwsContext,
        frame: [*c]av.AVFrame,
        packet: [*c]av.AVPacket,

        video_stream_index: usize,
        image_size: ImageSize,

        frame_count: usize = 0,

        pub fn init(io: std.Io, term: *Term, renderer: Renderer, filename: [:0]const u8) !Self {
            const FPS = 24;

            var fmt_context = try ptrCheck(av.avformat_alloc_context());
            try check(av.avformat_open_input(&fmt_context, filename, 0, 0));
            std.log.info("[FMT]\t{s}", .{fmt_context.*.iformat.*.long_name});

            _ = try checkNeg(av.avformat_find_stream_info(fmt_context, 0));

            var codec: [*c]av.AVCodec = undefined;
            var codec_params: [*c]av.AVCodecParameters = undefined;
            var video_stream_index: ?usize = null;

            for (0..fmt_context.*.nb_streams) |i| {
                const local_params = fmt_context.*.streams[i].*.codecpar;
                if (local_params.*.codec_type == av.AVMEDIA_TYPE_VIDEO) {
                    const local_codec = av.avcodec_find_decoder(local_params.*.codec_id);

                    if (local_codec == 0) {
                        std.log.warn("Unsupported codec", .{});
                        continue;
                    }

                    if (video_stream_index == null) {
                        video_stream_index = i;
                        codec = local_codec;
                        codec_params = local_params;
                    }
                    else {
                        std.log.warn("Multiple video streams", .{});
                    }
                }
                else {
                    std.log.info("Other stream found", .{});
                }
            }

            std.log.info("Codec: {s}", .{codec.*.long_name});
            std.log.info("Type: {}", .{codec.*.@"type"});

            const codec_context = try ptrCheck(av.avcodec_alloc_context3(codec));
            _ = try checkNeg(av.avcodec_parameters_to_context(codec_context, codec_params));
            _ = try checkNeg(av.avcodec_open2(codec_context, codec, 0));

            var skewed_width: usize = @intCast(codec_context.*.width);
            var skewed_height: usize = @intCast(codec_context.*.height);

            if (term.mode == GfxMode.blocks) {
                skewed_width *= 3;
                skewed_height *= 2;
            }

            const image_size = render.getScaledImgSize(skewed_width, skewed_height, term.size.cols, term.size.rows);
            const sws_context = av.sws_getContext(codec_context.*.width, codec_context.*.height, codec_context.*.pix_fmt, @intCast(image_size.width), @intCast(image_size.height), av.AV_PIX_FMT_RGB24, av.SWS_BILINEAR, 0, 0, 0) orelse @panic("");

            const frame = try ptrCheck(av.av_frame_alloc());
            const packet = try ptrCheck(av.av_packet_alloc());

            for (term.buffer) |*p| {
                p.* = Pixel.absent;
            }

            return Self {
                .io = io,
                .term = term,
                .renderer = renderer,
                .timer = .init(FPS),

                .fmt_context = fmt_context,
                .codec_context = codec_context,
                .sws_context = sws_context,
                .frame = frame,
                .packet = packet,

                .video_stream_index = video_stream_index orelse @panic("No video stream found"),

                .image_size = image_size,
            };
        }

        pub fn deinit(self: *Self) void {
            self.renderer.deinit();
            av.avformat_close_input(&self.fmt_context);
            av.av_packet_free(&self.packet);
            av.av_frame_free(&self.frame);
            av.avcodec_free_context(&self.codec_context);
            av.sws_freeContext(self.sws_context);
        }

        fn timerLog(timer: *anyopaque, delta: i96) !void {
            const p: *Timer(timerLog) = @alignCast(@ptrCast(timer));
            const self: *Self = @fieldParentPtr("timer", p);
            std.log.info("{} fps\t{} ms total\t{} ms render", .{
                @divTrunc(std.time.ns_per_s, delta),
                self.packet_time,
                self.term.last_render_time,
            });
        }

        pub fn run(self: *Self) !void {
            try self.timer.begin(self.io);

            while (av.av_read_frame(self.fmt_context, self.packet) >= 0) {
                if (self.packet.*.stream_index == self.video_stream_index) {
                    const packet_start = std.Io.Timestamp.now(self.io, .boot);
                    try self.processPacket();
                    const packet_end = std.Io.Timestamp.now(self.io, .boot);
                    self.packet_time = packet_start.durationTo(packet_end).toMilliseconds();

                    try self.timer.clock(self.io);
                }

                av.av_packet_unref(self.packet);
            }

            if (self.frame_count == 1 and !self.term.text) {
                while (true) 
                    try std.Io.sleep(self.io, .fromMilliseconds(100), .boot);
            }
        }

        fn renderFrame(self: *Self) !void {
            var frame_rgb = av.av_frame_alloc();
            const frame_size = av.av_image_get_buffer_size(av.AV_PIX_FMT_RGB24, @intCast(self.image_size.width), @intCast(self.image_size.height), 1);
            const frame_buffer: [*c]u8 = @ptrCast(av.av_malloc(@intCast(frame_size)));
            defer av.av_frame_free(&frame_rgb);
            defer av.av_free(frame_buffer);

            frame_rgb.*.width = @intCast(self.image_size.width);
            frame_rgb.*.height = @intCast(self.image_size.height);

            _ = try checkNeg(av.av_image_fill_arrays(&frame_rgb.*.data[0], &frame_rgb.*.linesize[0], frame_buffer, av.AV_PIX_FMT_RGB24, frame_rgb.*.width, frame_rgb.*.height, 1));
            _ = try checkNeg(av.sws_scale(self.sws_context, &self.frame.*.data[0], &self.frame.*.linesize[0], 0, self.codec_context.*.height, &frame_rgb.*.data[0], &frame_rgb.*.linesize[0]));
            try self.renderer.render(self.term, self.image_size, frame_rgb.*.data[0][0]);
            self.frame_count += 1;
            try self.term.render();
        }

        fn processPacket(self: *Self) !void {
            var response = try checkNeg(av.avcodec_send_packet(self.codec_context, self.packet));

            while (true) {
                response = av.avcodec_receive_frame(self.codec_context, self.frame);
                if (response == av.AVERROR(av.EAGAIN) or response == av.AVERROR_EOF) {
                    break;
                }
                _ = try checkNeg(response);
                try self.renderFrame();
            }
        }
    };
}
