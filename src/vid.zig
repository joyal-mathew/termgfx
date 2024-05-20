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
            try logger.log("Other stream found", .{});
        }
    }

    const video_stream_i: usize = video_stream_index orelse @panic("No video stream found");

    try logger.log("[INFO]\tVideo stream index: {}", .{video_stream_i});
    try logger.log("[INFO]\tCodec: {s}", .{codec.*.name});

    var codec_context = try ptrCheck(c.avcodec_alloc_context3(codec));
    _ = try checkNeg(c.avcodec_parameters_to_context(codec_context, codec_params));
    _ = try checkNeg(c.avcodec_open2(codec_context, codec, 0));

    var frame = try ptrCheck(c.av_frame_alloc());
    var packet = try ptrCheck(c.av_packet_alloc());

    var num_to_process: i8 = 8;
    var start = try Instant.now();

    while (c.av_read_frame(fmt_context, packet) >= 0) {
        if (packet.*.stream_index == video_stream_i) {
            try process_packet(term, logger, packet, codec_context, frame);
            try logger.log("[INFO]\tProcessed a packet", .{});

            while (true) {
                const end = try Instant.now();
                const delta = end.since(start);

                if (delta >= NS_PER_FRAME) {
                    try logger.log("[FPS]\t{}", .{std.time.ns_per_s / delta});
                    start = end;
                    break;
                }

                std.time.sleep(std.time.ns_per_s * 4);
            }

            num_to_process -= 1;
            if (num_to_process <= 0) {
                break;
            }
        }

        c.av_packet_unref(packet);
    }

    c.avformat_close_input(&fmt_context);
    c.av_packet_free(&packet);
    c.av_frame_free(&frame);
    c.avcodec_free_context(&codec_context);
}

fn valueToRgb(allocator: Allocator, values: [*c]u8, length: usize) ![]u8 {
    const rgbs = try allocator.alloc(u8, length * 3);
    for (rgbs, 0..) |*v, i| {
        v.* = values[i / 3];
    }
    return rgbs;
}

fn process_packet(term: anytype, logger: *Logger, packet: [*c]c.AVPacket, codec_context: [*c]c.AVCodecContext, frame: [*c]c.AVFrame) !void {
    var response = try checkNeg(c.avcodec_send_packet(codec_context, packet));

    while (true) {
        const x = c.avcodec_receive_frame(codec_context, frame);
        try logger.log("[X]\t{}", .{x});
        response = x;
        if (response == c.AVERROR(c.EAGAIN) or response == c.AVERROR_EOF) {
            break;
        }

        const rgb = try valueToRgb(term.allocator, frame.*.data[0], @intCast(frame.*.width * frame.*.height));
        img.drawImgScaled(term, rgb.ptr, frame.*.width, frame.*.height);
        try term.render();
    }
}
