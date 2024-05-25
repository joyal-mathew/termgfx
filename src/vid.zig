const std = @import("std");
const c = @import("c.zig");
const img = @import("img.zig");

const Logger = @import("Logger.zig");
const root = @import("root.zig");

const Allocator = std.mem.Allocator;
const Instant = std.time.Instant;
const File = std.fs.File;
const TermGfx = root.TermGfx;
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

pub fn run(term: anytype, logger: *Logger, filename: [:0]const u8) !void {
    const FPS = 24;
    const NS_PER_FRAME = std.time.ns_per_s / FPS;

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

    const video_stream_i: usize = video_stream_index orelse @panic("No video stream found");

    try logger.log("[INFO]\tVideo stream index: {}", .{video_stream_i});
    try logger.log("[INFO]\tCodec: {s}", .{codec.*.name});

    var codec_context = try ptrCheck(c.avcodec_alloc_context3(codec));
    _ = try checkNeg(c.avcodec_parameters_to_context(codec_context, codec_params));
    _ = try checkNeg(c.avcodec_open2(codec_context, codec, 0));

    const resized = img.getScaledImgSize(@intCast(codec_context.*.width), @intCast(codec_context.*.height), term.size.cols, term.size.rows);
    const sws_context = c.sws_getContext(codec_context.*.width, codec_context.*.height, codec_context.*.pix_fmt, @intCast(resized.width), @intCast(resized.height), c.AV_PIX_FMT_RGB24, c.SWS_BILINEAR, 0, 0, 0) orelse @panic("");

    var frame = try ptrCheck(c.av_frame_alloc());
    var packet = try ptrCheck(c.av_packet_alloc());

    var start = try Instant.now();

    while (c.av_read_frame(fmt_context, packet) >= 0) {
        if (packet.*.stream_index == video_stream_i) {
            try process_packet(term, packet, codec_context, sws_context, resized, frame);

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

        c.av_packet_unref(packet);
    }

    c.avformat_close_input(&fmt_context);
    c.av_packet_free(&packet);
    c.av_frame_free(&frame);
    c.avcodec_free_context(&codec_context);
    c.sws_freeContext(sws_context);
}

pub fn drawImage(term: anytype, image: [*c]u8, resized: img.ImageSize) void {
    const offset_x = (term.size.cols - resized.width) / 2;
    const offset_y = (term.size.rows - resized.height) / 2;

    for (term.buffer) |*p| {
        p.* = Pixel.absent;
    }

    for (0..resized.width) |x| {
        for (0..resized.height) |y| {
            const i = x + y * resized.width;
            const j = (x + offset_x) + (y + offset_y) * term.size.cols;
            term.buffer[j] = Pixel { .present = Color { .r = image[i * 3], .g = image[i * 3 + 1], .b = image[i * 3 + 2] } };
        }
    }
}

fn renderFrame(term: anytype, frame: [*c]c.AVFrame, sws_context: *c.SwsContext, resized: img.ImageSize, height: c_int) !void {
    var frame_rgb = c.av_frame_alloc();
    const frame_size = c.av_image_get_buffer_size(c.AV_PIX_FMT_RGB24, @intCast(resized.width), @intCast(resized.height), 1);
    const frame_buffer: [*c]u8 = @ptrCast(c.av_malloc(@intCast(frame_size)));
    defer c.av_frame_free(&frame_rgb);
    defer c.av_free(frame_buffer);

    frame_rgb.*.width = @intCast(resized.width);
    frame_rgb.*.height = @intCast(resized.height);

    _ = try checkNeg(c.av_image_fill_arrays(&frame_rgb.*.data, &frame_rgb.*.linesize, frame_buffer, c.AV_PIX_FMT_RGB24, frame_rgb.*.width, frame_rgb.*.height, 1));
    _ = try checkNeg(c.sws_scale(sws_context, &frame.*.data, &frame.*.linesize, 0, height, &frame_rgb.*.data, &frame_rgb.*.linesize));
    drawImage(term, frame_rgb.*.data[0], resized);
    try term.render();
}

fn process_packet(term: anytype, packet: [*c]c.AVPacket, codec_context: [*c]c.AVCodecContext, sws_context: *c.SwsContext, resized: img.ImageSize, frame: [*c]c.AVFrame) !void {
    var response = try checkNeg(c.avcodec_send_packet(codec_context, packet));

    while (true) {
        response = c.avcodec_receive_frame(codec_context, frame);
        if (response == c.AVERROR(c.EAGAIN) or response == c.AVERROR_EOF) {
            break;
        }
        _ = try checkNeg(response);
        try renderFrame(term, frame, sws_context, resized, codec_context.*.height);
    }
}
