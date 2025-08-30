pub const av = @cImport({
    @cInclude("libavcodec/avcodec.h");
    @cInclude("libavutil/imgutils.h");
    @cInclude("libavformat/avformat.h");
    @cInclude("libswscale/swscale.h");
});
