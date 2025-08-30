const std = @import("std");
const termgfx = @import("termgfx");
const av = @import("av.zig").av;

const logger = termgfx.logger;

const Allocator = std.mem.Allocator;
const Instant = std.time.Instant;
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

fn getScaledImgSize(src_w: usize, src_h: usize, dst_w: usize, dst_h: usize) ImageSize {
    const src_aspect_ratio = @as(f64, @floatFromInt(src_w)) / @as(f64, @floatFromInt(src_h));
    const dst_aspect_ratio = @as(f64, @floatFromInt(dst_w)) / @as(f64, @floatFromInt(dst_h));

    var resized_width: usize = undefined;
    var resized_height: usize = undefined;

    if (src_aspect_ratio < dst_aspect_ratio) {
        resized_height = dst_h;
        resized_width = @intFromFloat(@as(f64, @floatFromInt(resized_height)) * src_aspect_ratio);
    }
    else {
        resized_width = dst_w;
        resized_height = @intFromFloat(@as(f64, @floatFromInt(resized_width)) / src_aspect_ratio);
    }

    return ImageSize { .width = resized_width, .height = resized_height };
}

pub fn MediaPlayer(comptime Term: type, comptime Renderer: type) type {
    return struct {
        const Self = @This();

        term: *Term,
        renderer: Renderer,
        ns_per_frame: usize,

        fmt_context: [*c]av.AVFormatContext,
        codec_context: [*c]av.AVCodecContext,
        sws_context: *av.SwsContext,
        frame: [*c]av.AVFrame,
        packet: [*c]av.AVPacket,

        video_stream_index: usize,
        image_size: ImageSize,

        frame_count: usize = 0,

        pub fn init(term: *Term, renderer: Renderer, filename: [:0]const u8) !Self {
            const FPS = 24;

            var fmt_context = try ptrCheck(av.avformat_alloc_context());
            try check(av.avformat_open_input(&fmt_context, filename, 0, 0));
            try logger.log("[FMT]\t{s}", .{fmt_context.*.iformat.*.long_name});

            _ = try checkNeg(av.avformat_find_stream_info(fmt_context, 0));

            var codec: [*c]av.AVCodec = undefined;
            var codec_params: [*c]av.AVCodecParameters = undefined;
            var video_stream_index: ?usize = null;

            for (0..fmt_context.*.nb_streams) |i| {
                const local_params = fmt_context.*.streams[i].*.codecpar;
                if (local_params.*.codec_type == av.AVMEDIA_TYPE_VIDEO) {
                    const local_codec = av.avcodec_find_decoder(local_params.*.codec_id);

                    if (local_codec == 0) {
                        try logger.log("[WARN]\tUnsupported codec", .{});
                        continue;
                    }

                    if (video_stream_index == null) {
                        video_stream_index = i;
                        codec = local_codec;
                        codec_params = local_params;
                    }
                    else {
                        try logger.log("[WARN]\tMultiple video streams", .{});
                    }
                }
                else {
                    try logger.log("[INFO]\tOther stream found", .{});
                }
            }

            try logger.log("[INFO]\tCodec: {s}", .{codec.*.long_name});
            try logger.log("[INFO]\tType: {}", .{codec.*.@"type"});

            const codec_context = try ptrCheck(av.avcodec_alloc_context3(codec));
            _ = try checkNeg(av.avcodec_parameters_to_context(codec_context, codec_params));
            _ = try checkNeg(av.avcodec_open2(codec_context, codec, 0));

            var skewed_width: usize = @intCast(codec_context.*.width);
            var skewed_height: usize = @intCast(codec_context.*.height);

            if (term.mode == GfxMode.blocks) {
                skewed_width *= 3;
                skewed_height *= 2;
            }

            const image_size = getScaledImgSize(skewed_width, skewed_height, term.size.cols, term.size.rows);
            const sws_context = av.sws_getContext(codec_context.*.width, codec_context.*.height, codec_context.*.pix_fmt, @intCast(image_size.width), @intCast(image_size.height), av.AV_PIX_FMT_RGB24, av.SWS_BILINEAR, 0, 0, 0) orelse @panic("");

            const frame = try ptrCheck(av.av_frame_alloc());
            const packet = try ptrCheck(av.av_packet_alloc());

            for (term.buffer) |*p| {
                p.* = Pixel.absent;
            }

            return Self {
                .term = term,
                .renderer = renderer,
                .ns_per_frame = std.time.ns_per_s / FPS,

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

        pub fn run(self: *Self) !void {
            var start = try Instant.now();

            while (av.av_read_frame(self.fmt_context, self.packet) >= 0) {
                if (self.packet.*.stream_index == self.video_stream_index) {
                    const packet_start = try Instant.now();
                    try self.process_packet();
                    const packet_end = try Instant.now();
                    const packet_time = packet_end.since(packet_start) / std.time.ns_per_ms;

                    while (true) {
                        const end = try Instant.now();
                        const delta = end.since(start);

                        if (delta >= self.ns_per_frame) {
                            try logger.log("[INFO]\t{} fps\t{} ms total\t{} ms render", .{
                                std.time.ns_per_s / delta,
                                packet_time,
                                self.term.last_render_time,
                            });

                            start = end;
                            break;
                        }

                        std.Thread.sleep((self.ns_per_frame - delta) / 2);
                    }
                }

                av.av_packet_unref(self.packet);
            }

            if (self.frame_count == 1 and !self.term.text) {
                try logger.flush();

                while (true) {
                    std.Thread.sleep(100 * std.time.ns_per_ms);
                }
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

            _ = try checkNeg(av.av_image_fill_arrays(&frame_rgb.*.data, &frame_rgb.*.linesize, frame_buffer, av.AV_PIX_FMT_RGB24, frame_rgb.*.width, frame_rgb.*.height, 1));
            _ = try checkNeg(av.sws_scale(self.sws_context, &self.frame.*.data, &self.frame.*.linesize, 0, self.codec_context.*.height, &frame_rgb.*.data, &frame_rgb.*.linesize));
            try self.renderer.render(self.term, self.image_size, frame_rgb.*.data[0]);
            self.frame_count += 1;
            try self.term.render();
        }

        fn process_packet(self: *Self) !void {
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
