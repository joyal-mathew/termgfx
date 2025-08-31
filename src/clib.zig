pub const clib = @cImport({
    @cInclude("libavcodec/avcodec.h");
    @cInclude("libavutil/imgutils.h");
    @cInclude("libavformat/avformat.h");
    @cInclude("libswscale/swscale.h");
    @cInclude("X11/Xlib.h");
    @cInclude("X11/Xutil.h");
});
