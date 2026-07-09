const std = @import("std");

pub const ENTER_ALTERNATE_BUFFER = "\x1B[?1049h";
pub const LEAVE_ALTERNATE_BUFFER = "\x1B[?1049l";
pub const MOVE_CURSOR_TO_HOME    = "\x1B[H";
pub const HIDE_CURSOR            = "\x1B[?25l";
pub const SHOW_CURSOR            = "\x1B[?25h";
pub const ENABLE_MOUSE           = "\x1B[?1000h";

const RGB_FMT = "\x1B[38;2;000;000;000m";
const RGB_LEN = RGB_FMT.len;

pub const Element = enum {
    fg,
    bg,
};

pub fn rgb(red: u8, green: u8, blue: u8, elem: Element) [RGB_LEN]u8 {
    var r = red;
    var g = green;
    var b = blue;

    var buffer: [RGB_LEN]u8 = undefined;
    @memcpy(buffer[0..RGB_LEN], RGB_FMT[0..RGB_LEN]);

    buffer[9] = '0' + r % 10; r /= 10;
    buffer[8] = '0' + r % 10; r /= 10;
    buffer[7] = '0' + r % 10; r /= 10;
    buffer[13] = '0' + g % 10; g /= 10;
    buffer[12] = '0' + g % 10; g /= 10;
    buffer[11] = '0' + g % 10; g /= 10;
    buffer[17] = '0' + b % 10; b /= 10;
    buffer[16] = '0' + b % 10; b /= 10;
    buffer[15] = '0' + b % 10; b /= 10;

    if (elem == Element.bg) {
        buffer[2] = '4';
    }

    return buffer;
}

pub const Event = union(enum) {
    key_press: u8,
    mouse_move: [2]u32,
};

pub const EventParser = struct {
    input: []const u8,
    i: usize = 0,

    pub fn init(input: []const u8) EventParser {
        return .{ .input = input };
    }

    pub fn next(self: *EventParser) ?Event {
        _ = self;
    }
};
