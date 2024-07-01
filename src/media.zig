const std = @import("std");
const c = @import("c.zig");

const logger = @import("logger.zig");
const root = @import("root.zig");

const Allocator = std.mem.Allocator;
const Instant = std.time.Instant;
const File = std.fs.File;
const Pixel = root.Pixel;
const Color = root.Color;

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

const ImageSize = struct {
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

pub fn drawImage(term: anytype, image_size: ImageSize, image: [*c]u8) void {
    const offset_x = (term.size.cols - image_size.width) / 2;
    const offset_y = (term.size.rows - image_size.height) / 2;

    for (0..image_size.width) |x| {
        for (0..image_size.height) |y| {
            const i = x + y * image_size.width;
            const j = (x + offset_x) + (y + offset_y) * term.size.cols;
            term.buffer[j] = Pixel { .present = Color { .r = image[i * 3], .g = image[i * 3 + 1], .b = image[i * 3 + 2] } };
        }
    }
}

pub fn drawEdges(term: anytype, image_size: ImageSize, image: [*c]u8) void {
    const THRESHOLD = (1 << 6) - 1;

    const offset_x = (term.size.cols - image_size.width) / 2;
    const offset_y = (term.size.rows - image_size.height) / 2;

    for (0..image_size.width) |x| {
        for (0..image_size.height) |y| {
            var r_value: i16 = 0;
            var g_value: i16 = 0;
            var b_value: i16 = 0;
            var count: i16 = 0;

            for (0..3) |dx| {
                for (0..3) |dy| {
                    if (dx == 0 and dy == 0) {
                        continue;
                    }

                    const tx = @as(isize, @intCast(x)) + @as(isize, @intCast(dx)) - 1;
                    const ty = @as(isize, @intCast(y)) + @as(isize, @intCast(dy)) - 1;

                    if (tx >= 0 and tx < image_size.width and ty >= 0 and ty < image_size.height) {
                        const i = tx + ty * @as(isize, @intCast(image_size.width));
                        r_value -= @as(i16, @intCast(image[@as(usize, @intCast(i)) * 3]));
                        g_value -= @as(i16, @intCast(image[@as(usize, @intCast(i)) * 3 + 1]));
                        b_value -= @as(i16, @intCast(image[@as(usize, @intCast(i)) * 3 + 2]));
                        count += 1;
                    }
                }
            }

            const i = x + y * image_size.width;
            const j = (x + offset_x) + (y + offset_y) * term.size.cols;

            r_value += @as(i16, image[i * 3]) * count;
            g_value += @as(i16, image[i * 3 + 1]) * count;
            b_value += @as(i16, image[i * 3 + 2]) * count;

            if (r_value > THRESHOLD or g_value > THRESHOLD or b_value > THRESHOLD) {
                term.buffer[j] = Pixel { .present = Color { .r = image[i * 3], .g = image[i * 3 + 1], .b = image[i * 3 + 2] } };
            }
            else {
                term.buffer[j] = Pixel.absent;
            }
        }
    }
}

pub fn MediaPlayer(comptime Term: type, render_fn: fn (term: anytype, image_size: ImageSize, image: [*c]u8) void) type {
    return struct {
        const Self = @This();

        term: *Term,
        ns_per_frame: usize,

        fmt_context: [*c]c.AVFormatContext,
        codec_context: [*c]c.AVCodecContext,
        sws_context: *c.SwsContext,
        frame: [*c]c.AVFrame,
        packet: [*c]c.AVPacket,

        video_stream_index: usize,
        image_size: ImageSize,

        frame_count: usize = 0,

        pub fn init(term: *Term, filename: [:0]const u8) !Self {
            const FPS = 24;

            var fmt_context = try ptrCheck(c.avformat_alloc_context());
            try check(c.avformat_open_input(&fmt_context, filename, 0, 0));
            try logger.log("[FMT]\t{s}", .{fmt_context.*.iformat.*.long_name});

            _ = try checkNeg(c.avformat_find_stream_info(fmt_context, 0));

            var codec: [*c]c.AVCodec = undefined;
            var codec_params: [*c]c.AVCodecParameters = undefined;
            var video_stream_index: ?usize = null;

            for (0..fmt_context.*.nb_streams) |i| {
                const local_params = fmt_context.*.streams[i].*.codecpar;
                if (local_params.*.codec_type == c.AVMEDIA_TYPE_VIDEO) {
                    const local_codec = c.avcodec_find_decoder(local_params.*.codec_id);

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

            const codec_context = try ptrCheck(c.avcodec_alloc_context3(codec));
            _ = try checkNeg(c.avcodec_parameters_to_context(codec_context, codec_params));
            _ = try checkNeg(c.avcodec_open2(codec_context, codec, 0));

            const image_size = getScaledImgSize(@intCast(codec_context.*.width), @intCast(codec_context.*.height), term.size.cols, term.size.rows);
            const sws_context = c.sws_getContext(codec_context.*.width, codec_context.*.height, codec_context.*.pix_fmt, @intCast(image_size.width), @intCast(image_size.height), c.AV_PIX_FMT_RGB24, c.SWS_BILINEAR, 0, 0, 0) orelse @panic("");

            const frame = try ptrCheck(c.av_frame_alloc());
            const packet = try ptrCheck(c.av_packet_alloc());

            for (term.buffer) |*p| {
                p.* = Pixel.absent;
            }

            return Self {
                .term = term,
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
            c.avformat_close_input(&self.fmt_context);
            c.av_packet_free(&self.packet);
            c.av_frame_free(&self.frame);
            c.avcodec_free_context(&self.codec_context);
            c.sws_freeContext(self.sws_context);
        }

        pub fn run(self: *Self) !void {
            var start = try Instant.now();

            while (c.av_read_frame(self.fmt_context, self.packet) >= 0) {
                if (self.packet.*.stream_index == self.video_stream_index) {
                    const packet_start = try Instant.now();
                    try self.process_packet();
                    const packet_end = try Instant.now();
                    try logger.log("[INFO]\tDecode + Render time: {}", .{packet_end.since(packet_start) / std.time.ns_per_ms});

                    while (true) {
                        const end = try Instant.now();
                        const delta = end.since(start);

                        if (delta >= self.ns_per_frame) {
                            try logger.log("[FPS]\t{}", .{std.time.ns_per_s / delta});
                            start = end;
                            break;
                        }

                        std.time.sleep(std.time.ns_per_us);
                    }
                }

                c.av_packet_unref(self.packet);
            }

            if (self.frame_count == 1) {
                try logger.flush();

                while (true) {
                    std.time.sleep(100 * std.time.ns_per_ms);
                }
            }
        }

        fn renderFrame(self: *Self) !void {
            var frame_rgb = c.av_frame_alloc();
            const frame_size = c.av_image_get_buffer_size(c.AV_PIX_FMT_RGB24, @intCast(self.image_size.width), @intCast(self.image_size.height), 1);
            const frame_buffer: [*c]u8 = @ptrCast(c.av_malloc(@intCast(frame_size)));
            defer c.av_frame_free(&frame_rgb);
            defer c.av_free(frame_buffer);

            frame_rgb.*.width = @intCast(self.image_size.width);
            frame_rgb.*.height = @intCast(self.image_size.height);

            _ = try checkNeg(c.av_image_fill_arrays(&frame_rgb.*.data, &frame_rgb.*.linesize, frame_buffer, c.AV_PIX_FMT_RGB24, frame_rgb.*.width, frame_rgb.*.height, 1));
            _ = try checkNeg(c.sws_scale(self.sws_context, &self.frame.*.data, &self.frame.*.linesize, 0, self.codec_context.*.height, &frame_rgb.*.data, &frame_rgb.*.linesize));
            render_fn(self.term, self.image_size, frame_rgb.*.data[0]);
            self.frame_count += 1;
            try self.term.render();
        }

        fn process_packet(self: *Self) !void {
            var response = try checkNeg(c.avcodec_send_packet(self.codec_context, self.packet));

            while (true) {
                response = c.avcodec_receive_frame(self.codec_context, self.frame);
                if (response == c.AVERROR(c.EAGAIN) or response == c.AVERROR_EOF) {
                    break;
                }
                _ = try checkNeg(response);
                try self.renderFrame();
            }
        }
    };
}
