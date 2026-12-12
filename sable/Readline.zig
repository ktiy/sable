gpa: std.mem.Allocator,
out: *std.Io.Writer,
buf: std.ArrayList(u8) = .empty,
hist: std.ArrayList([]u8) = .empty,
pos: usize = 0,
row: usize = 0,

pub fn init(
    gpa: std.mem.Allocator,
    out: *std.Io.Writer,
    col: bool,
) Readline {
    const tty = plat.is_tty();
    colour.enabled = tty and col;
    plat.setup_output(tty);
    return .{ .gpa = gpa, .out = out };
}

pub fn deinit(self: *Readline) void {
    self.buf.deinit(self.gpa);
    for (self.hist.items) |h| self.gpa.free(h);
    self.hist.deinit(self.gpa);
}

pub fn read_line(self: *Readline, prompt: []const u8) ![:0]const u8 {
    self.buf.clearRetainingCapacity();
    self.pos = 0;
    self.row = 0;

    const saved = plat.enter() catch |e| {
        if (e == error.NotATerminal) return self.plain(prompt);
        return e;
    };
    defer plat.leave(saved);

    var hist = self.hist.items.len;
    try self.render(prompt);

    var state: enum { start, backslash } = .start;
    while (true) {
        const c = try plat.read_byte();
        const bs = state == .backslash;

        if (bs) {
            state = .start;
            if (std.mem.findScalar(u32, glyphs.ukeys, c)) |k| {
                self.pos -= 1;
                _ = self.buf.orderedRemove(self.pos);
                try self.insert_cp(@intCast(glyphs.uglyphs[k]));
                try self.render(prompt);
                continue;
            }
        }

        switch (c) {
            '\r' => {
                const balanced = try self.balanced_brackets();
                if (bs or !balanced) {
                    try self.insert("\n");
                } else {
                    self.pos = self.buf.items.len;
                    try self.render(prompt);
                    try self.out.writeAll("\r\n");
                    self.row = 0;
                    try self.out.flush();

                    const hist_item = try self.gpa.dupe(u8, self.buf.items);
                    if (self.buf.items.len > 0) {
                        try self.hist.append(self.gpa, hist_item);
                    }

                    return self.finish();
                }
            },
            '\n' => {
                try self.insert("\n");
            },
            3 => {
                try self.out.writeAll("^C\r\n");
                try self.out.flush();
                return error.Interrupted;
            },
            4 => if (self.buf.items.len == 0) {
                try self.out.writeAll("\r\n");
                try self.out.flush();
                return error.Eof;
            } else self.del_next(),
            127, 8 => if (self.pos > 0) {
                const p = self.prev();
                self.buf.replaceRangeAssumeCapacity(p, self.pos - p, "");
                self.pos = p;
            },
            1 => self.pos = 0,
            5 => self.pos = self.buf.items.len,
            2 => self.pos = self.prev(),
            6 => self.pos = self.next(),
            11 => self.buf.shrinkRetainingCapacity(self.pos),
            21 => {
                self.buf.replaceRangeAssumeCapacity(0, self.pos, "");
                self.pos = 0;
            },
            27 => switch (try plat.read_byte()) { // ESC [ x
                '[' => switch (try plat.read_byte()) {
                    'A' => if (hist > 0) {
                        hist -= 1;
                        try self.set(self.hist.items[hist]);
                    },
                    'B' => if (hist < self.hist.items.len) {
                        hist += 1;
                        try self.set(if (hist == self.hist.items.len) "" else self.hist.items[hist]);
                    },
                    'C' => self.pos = self.next(),
                    'D' => self.pos = self.prev(),
                    'H' => self.pos = 0,
                    'F' => self.pos = self.buf.items.len,
                    '3' => {
                        _ = try plat.read_byte(); // '~'
                        self.del_next();
                    },
                    else => {},
                },
                else => {},
            },
            '\\' => {
                try self.insert("\\");
                state = .backslash;
            },
            0x80...0xff => { // UTF-8 lead byte: read the whole sequence
                var seq: [4]u8 = undefined;
                seq[0] = c;
                const n = std.unicode.utf8ByteSequenceLength(c) catch continue;
                for (seq[1..n]) |*b| b.* = try plat.read_byte();
                try self.insert(seq[0..n]);
            },
            else => |x| {
                if (x >= 32 and x <= 126) try self.insert(&.{x});
            },
        }
        try self.render(prompt);
    }
}

fn balanced_brackets(rl: *Readline) !bool {
    try rl.buf.append(rl.gpa, 0);
    defer _ = rl.buf.pop();

    const buf = rl.buf.items[0 .. rl.buf.items.len - 1 :0];
    var lex = sbl.Token.Lexer.init(buf, 0);

    var i: isize = 0;
    while (true) {
        const t = lex.next() catch return true; // let eval report lex errors
        switch (t.kind) {
            .eof => break,
            .paren_open, .brace_open, .array_open => i += 1,
            .paren_close, .brace_close, .array_close => i -= 1,
            else => {},
        }
    }
    return i <= 0;
}

fn render(rl: *Readline, prompt: []const u8) !void {
    const w = rl.out;
    const text = rl.buf.items;

    if (rl.row > 0) try w.print("\x1b[{d}A", .{rl.row});
    try w.writeAll("\r\x1b[J");

    var rows: usize = 1;
    try rl.lead(prompt, true);
    for (text) |ch| {
        if (ch == '\n') {
            try w.writeAll("\r\n");
            try rl.lead(prompt, false);
            rows += 1;
        } else try w.writeByte(ch);
    }

    var row: usize = 0;
    var start: usize = 0;
    for (text[0..rl.pos], 0..) |ch, i| {
        if (ch == '\n') {
            row += 1;
            start = i + 1;
        }
    }
    const lead_w = try std.unicode.utf8CountCodepoints(prompt);

    const line = text[start..rl.pos];
    const line_cnt = try std.unicode.utf8CountCodepoints(line);
    const col = lead_w + line_cnt;

    if (rows - 1 > row) try w.print("\x1b[{d}A", .{rows - 1 - row});
    try w.print("\x1b[{d}G", .{col + 1});
    rl.row = row;
    try w.flush();
}

fn lead(rl: *Readline, prompt: []const u8, first: bool) !void {
    const cont = "… ";
    const w = rl.out;
    if (first) {
        if (colour.enabled) try w.writeAll(theme.prompt);
        try w.writeAll(prompt);
    } else {
        const width = try std.unicode.utf8CountCodepoints(prompt);
        if (colour.enabled) try w.writeAll(colour.bright_black);
        for (0..width -| 2) |_| try w.writeByte(' ');
        try w.writeAll(cont);
    }
    if (colour.enabled) try w.writeAll(colour.reset);
}

fn insert(rl: *Readline, s: []const u8) !void {
    try rl.buf.insertSlice(rl.gpa, rl.pos, s);
    rl.pos += s.len;
}

fn insert_cp(rl: *Readline, cp: u21) !void {
    var b: [4]u8 = undefined;
    try rl.insert(b[0..try std.unicode.utf8Encode(cp, &b)]);
}

fn set(rl: *Readline, s: []const u8) !void {
    rl.buf.clearRetainingCapacity();
    try rl.buf.appendSlice(rl.gpa, s);
    rl.pos = s.len;
}

fn prev(rl: *Readline) usize {
    var p = rl.pos;
    while (p > 0) {
        p -= 1;
        if (rl.buf.items[p] & 0xc0 != 0x80) break;
    }
    return p;
}

fn next(rl: *Readline) usize {
    var p = rl.pos;
    if (p < rl.buf.items.len) p += 1;
    while (p < rl.buf.items.len and rl.buf.items[p] & 0xc0 == 0x80) p += 1;
    return p;
}

fn del_next(rl: *Readline) void {
    const n = rl.next();
    rl.buf.replaceRangeAssumeCapacity(rl.pos, n - rl.pos, "");
}

fn finish(rl: *Readline) ![:0]const u8 {
    try rl.buf.append(rl.gpa, 0);
    return rl.buf.items[0 .. rl.buf.items.len - 1 :0];
}

fn plain(rl: *Readline, prompt: []const u8) ![:0]const u8 {
    try rl.out.writeAll(prompt);
    try rl.out.flush();
    while (true) {
        const c = plat.read_byte() catch |e| {
            if (e == error.Eof and rl.buf.items.len > 0) break;
            return e;
        };
        if (c == '\n') break;
        try rl.buf.append(rl.gpa, c);
    }
    return rl.finish();
}

pub fn write_bytes(rl: *Readline, bytes: []const u8) void {
    rl.out.writeAll(bytes) catch @panic("stdout");
}

pub fn colour_print(
    rl: *Readline,
    comptime style: []const u8,
    comptime fmt: []const u8,
    args: anytype,
) void {
    colour.print(rl.out, style, fmt, args) catch @panic("stdout");
}

const theme = struct {
    const c = colour;
    const prompt = c.bright_green ++ c.bold;
    const err = c.red;
    const result = c.bright_black;
};

pub const colour = struct {
    pub var enabled = true;

    pub const reset = "\x1b[0m";
    pub const bold = "\x1b[1m";
    pub const dim = "\x1b[2m";
    pub const italic = "\x1b[3m";
    pub const underline = "\x1b[4m";

    pub const black = "\x1b[30m";
    pub const red = "\x1b[31m";
    pub const green = "\x1b[32m";
    pub const yellow = "\x1b[33m";
    pub const blue = "\x1b[34m";
    pub const magenta = "\x1b[35m";
    pub const cyan = "\x1b[36m";
    pub const white = "\x1b[37m";

    pub const bright_black = "\x1b[90m";
    pub const bright_red = "\x1b[91m";
    pub const bright_green = "\x1b[92m";
    pub const bright_yellow = "\x1b[93m";
    pub const bright_blue = "\x1b[94m";
    pub const bright_magenta = "\x1b[95m";
    pub const bright_cyan = "\x1b[96m";
    pub const bright_white = "\x1b[97m";

    pub fn fg256(comptime n: u8) []const u8 {
        return std.fmt.comptimePrint("\x1b[38;5;{d}m", .{n});
    }

    pub fn rgb(comptime r: u8, comptime g: u8, comptime b: u8) []const u8 {
        return std.fmt.comptimePrint("\x1b[38;2;{d};{d};{d}m", .{ r, g, b });
    }

    pub fn wrap(comptime style: []const u8, comptime text: []const u8) []const u8 {
        return if (enabled) style ++ text ++ reset else text;
    }

    pub fn print(w: *std.Io.Writer, comptime style: []const u8, comptime fmt: []const u8, args: anytype) !void {
        if (enabled) try w.writeAll(style);
        try w.print(fmt, args);
        if (enabled) try w.writeAll(reset);
    }
};

pub const plat = if (builtin.os.tag == .windows) struct {
    const H = ?*anyopaque;
    extern "kernel32" fn GetStdHandle(u32) callconv(.winapi) H;
    extern "kernel32" fn GetConsoleMode(H, *u32) callconv(.winapi) i32;
    extern "kernel32" fn SetConsoleMode(H, u32) callconv(.winapi) i32;
    extern "kernel32" fn GetConsoleCP() callconv(.winapi) u32;
    extern "kernel32" fn GetConsoleOutputCP() callconv(.winapi) u32;
    extern "kernel32" fn SetConsoleCP(u32) callconv(.winapi) i32;
    extern "kernel32" fn SetConsoleOutputCP(u32) callconv(.winapi) i32;
    extern "kernel32" fn ReadFile(H, [*]u8, u32, *u32, ?*anyopaque) callconv(.winapi) i32;

    var stdin: H = undefined;
    var stdout: H = undefined;

    const Saved = struct { im: u32, om: u32, icp: u32, ocp: u32 };

    fn enter() !Saved {
        const hi = stdin;
        const ho = stdout;
        var s: Saved = .{ .im = 0, .om = 0, .icp = GetConsoleCP(), .ocp = GetConsoleOutputCP() };
        if (GetConsoleMode(hi, &s.im) == 0) return error.NotATerminal;
        _ = GetConsoleMode(ho, &s.om);
        _ = SetConsoleMode(hi, (s.im & ~@as(u32, 0x7)) | 0x200); // -processed/-line/-echo, +VT input
        _ = SetConsoleMode(ho, s.om | 0x5); // +processed, +VT output
        _ = SetConsoleCP(65001);
        _ = SetConsoleOutputCP(65001);
        return s;
    }

    fn leave(s: Saved) void {
        _ = SetConsoleMode(stdin, s.im);
        _ = SetConsoleMode(stdout, s.om);
        _ = SetConsoleCP(s.icp);
        _ = SetConsoleOutputCP(s.ocp);
    }

    fn read_byte() !u8 {
        var b: [1]u8 = undefined;
        var n: u32 = 0;
        if (ReadFile(stdin, &b, 1, &n, null) == 0 or n == 0) return error.Eof;
        return b[0];
    }

    fn is_tty() bool {
        var m: u32 = 0;
        return GetConsoleMode(stdin, &m) != 0 and
            GetConsoleMode(stdout, &m) != 0;
    }

    fn setup_output(tty: bool) void {
        stdin = GetStdHandle(0xFFFFFFF6);
        stdout = GetStdHandle(0xFFFFFFF5);
        if (!tty) return;

        var om: u32 = 0;
        if (GetConsoleMode(stdout, &om) != 0) _ = SetConsoleMode(stdout, om | 0x5);
        _ = SetConsoleOutputCP(65001);
    }
} else struct {
    const posix = std.posix;
    const Saved = posix.termios;

    fn enter() !Saved {
        const old = posix.tcgetattr(posix.STDIN_FILENO) catch return error.NotATerminal;
        var raw = old;
        raw.lflag.ECHO = false;
        raw.lflag.ICANON = false;
        raw.lflag.ISIG = false;
        raw.lflag.IEXTEN = false;
        raw.iflag.ICRNL = false;
        raw.iflag.IXON = false;
        raw.cc[@backingInt(posix.V.MIN)] = 1;
        raw.cc[@backingInt(posix.V.TIME)] = 0;
        try posix.tcsetattr(posix.STDIN_FILENO, .FLUSH, raw);
        return old;
    }

    fn leave(s: Saved) void {
        posix.tcsetattr(posix.STDIN_FILENO, .FLUSH, s) catch {};
    }

    fn read_byte() !u8 {
        var b: [1]u8 = undefined;
        if (try posix.read(posix.STDIN_FILENO, &b) == 0) return error.Eof;
        return b[0];
    }

    fn is_tty() bool {
        _ = posix.tcgetattr(posix.STDIN_FILENO) catch return false;
        _ = posix.tcgetattr(posix.STDOUT_FILENO) catch return false;
        return true;
    }

    fn setup_output(_: bool) void {}
};

pub const Readline = @This();
const std = @import("std");
const sbl = @import("sbl");
const builtin = @import("builtin");
const glyphs = @import("glyphs.zig");
const Repl = sbl.Repl;
const linux = std.os.linux;
