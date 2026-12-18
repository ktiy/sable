k: Kind,
x: Data,

pub fn num(x: f64) Cell {
    return .{
        .k = .num,
        .x = .{ .num = x },
    };
}

pub fn byte(x: u8) Cell {
    return .{
        .k = .byte,
        .x = .{ .byte = x },
    };
}

pub fn char(x: u32) Cell {
    return .{
        .k = .char,
        .x = .{ .char = x },
    };
}

pub fn array(x: Array) Cell {
    return .{
        .k = .array,
        .x = .{ .array = x.header },
    };
}

pub fn none() Cell {
    return .{
        .k = .none,
        .x = undefined,
    };
}

pub fn sym(x: sbl.SymTable.Symbol) Cell {
    return .{
        .k = .sym,
        .x = .{ .sym = @backingInt(x) },
    };
}

// zig fmt: off
pub fn is_num  (x: Cell) bool { return x.k == .num; }
pub fn is_byte (x: Cell) bool { return x.k == .byte; }
pub fn is_char (x: Cell) bool { return x.k == .char; }
pub fn is_sym  (x: Cell) bool { return x.k == .sym; }
pub fn is_array(x: Cell) bool { return x.k == .array; }
pub fn empty   (x: Cell) bool { return x.k == .none; }
pub fn atom    (x: Cell) bool { return x.k != .array; }
pub fn numeric (x: Cell) bool { return x.k.numeric(); }
// zig fmt: on

pub fn get(x: Cell, i: usize) Err.Bounds!Cell {
    if (x.atom()) return x;

    const arr = x.into(.array);
    if (i >= arr.sz()) return error.Bounds;

    return arr.get_own(i);
}

pub fn get_unchecked(x: Cell, i: usize) Cell {
    if (x.atom()) return x;

    const arr = x.into(.array);
    std.debug.assert(i < arr.sz());

    return arr.get_own(i);
}

pub fn get_wrap(x: Cell, i: usize) Cell {
    if (x.atom()) return x;
    const arr = x.into(.array);
    return arr.get_own(i % arr.header.len);
}

pub fn promote(a: Cell, x: Cell) Kind {
    return a.k.promote(x.k);
}

pub fn To(comptime k: Kind) type {
    return switch (k) {
        .num => f64,
        .byte => u8,
        .char => u32,
        .sym => u32,
        .array => Array,
        .none => void,
    };
}

pub fn into(self: Cell, comptime k: Kind) To(k) {
    std.debug.assert(self.k == k);
    return switch (k) {
        .num => self.x.num,
        .byte => self.x.byte,
        .char => self.x.char,
        .sym => self.x.sym,
        .array => Array{ .header = self.x.array },
        .none => {},
    };
}

pub fn coerce(self: Cell, comptime k: Kind) To(k) {
    std.debug.assert(self.numeric());

    return switch (k) {
        .num => switch (self.k) {
            .num => self.x.num,
            .byte => @floatFromInt(self.x.byte),
            .char => @floatFromInt(self.x.char),
            else => unreachable,
        },
        .char => switch (self.k) {
            .num => @intFromFloat(self.x.num),
            .byte => @as(u32, self.x.byte),
            .char => self.x.char,
            else => unreachable,
        },
        .byte => switch (self.k) {
            .num => @intFromFloat(self.x.num),
            .byte => self.x.byte,
            .char => @truncate(self.x.char),
            else => unreachable,
        },
        else => unreachable,
    };
}

pub fn compare(x: Cell, y: Cell) std.math.Order {
    std.debug.assert(x.numeric() and y.numeric());

    const k = x.promote(y);
    return switch (k) {
        .num => |j| compare_num(
            x.coerce(j),
            y.coerce(j),
        ),
        .char => |j| std.math.order(
            x.coerce(j),
            y.coerce(j),
        ),
        .byte => |j| std.math.order(
            x.coerce(j),
            y.coerce(j),
        ),
        else => unreachable,
    };
}

pub fn eql(x: Cell, y: Cell) bool {
    if (x.k == .sym or y.k == .sym) {
        if (x.k != y.k) return false;
        return x.x.sym == y.x.sym;
    }
    if (x.empty() or y.empty()) return x.k == y.k;
    return x.compare(y) == .eq;
}

pub fn dupe(x: Cell) Cell {
    if (x.is_array()) _ = x.into(.array).ref();
    return x;
}

pub fn copy_own(dst: []Cell, src: []const Cell) void {
    for (dst, src) |*d, s| d.* = s.dupe();
}

pub fn release(x: Cell, gpa: std.mem.Allocator) void {
    if (x.is_array()) x.into(.array).release(gpa);
}

fn compare_num(x: f64, y: f64) std.math.Order {
    const x_nan = std.math.isNan(x);
    const y_nan = std.math.isNan(y);
    if (x_nan and y_nan) return .eq;
    if (x_nan) return .gt;
    if (y_nan) return .lt;
    return std.math.order(x, y);
}

pub fn format(self: Cell, w: *std.Io.Writer) !void {
    switch (self.k) {
        .num => try w.print("{d}", .{self.into(.num)}),
        .byte => try w.print("#{x}", .{self.into(.byte)}),
        .char => {
            const cp: u21 = @truncate(self.into(.char));
            var buf: [4]u8 = undefined;
            const len = std.unicode.utf8Encode(cp, &buf) catch {
                try w.print("(char #{X})", .{cp});
                return;
            };
            try w.print("'{s}", .{buf[0..len]});
        },
        .sym => {
            try w.print("(sym {d})", .{self.into(.sym)});
        },
        .array => {
            const arr = self.into(.array);
            if (arr.ty() == .char and arr.ra() == 1)
                return fmt_string(w, arr);
            var iter = arr.iter();
            try fmt_dims(w, &iter, arr.shape()[0..arr.ra()]);
        },
        .none => try w.print("(none)", .{}),
    }
}

fn fmt_string(
    w: *std.Io.Writer,
    arr: sbl.Array,
) !void {
    try w.writeByte('"');
    for (arr.char_slice()) |cp| switch (cp) {
        0 => try w.writeAll("\\0"),
        '\n' => try w.writeAll("\\n"),
        '\r' => try w.writeAll("\\r"),
        '\t' => try w.writeAll("\\t"),
        '\"' => try w.writeAll("\\\""),
        else => try w.print("{u}", .{@as(u21, @intCast(cp))}),
    };
    try w.writeByte('"');
}

// TODO: nicer array formatting
fn fmt_dims(
    w: *std.Io.Writer,
    iter: *sbl.ArrayIterator,
    shape: []const i64,
) !void {
    try w.writeAll("[");
    const dim: usize = @intCast(shape[0]);
    for (0..dim) |i| {
        if (i != 0) {
            try w.writeAll(" ");
        }
        if (shape.len == 1) {
            const x = iter.next().?;
            try w.print("{f}", .{x});
        } else {
            try fmt_dims(w, iter, shape[1..]);
        }
    }
    try w.writeAll("]");
}

pub const Kind = enum(u8) {
    num,
    byte,
    char,
    array,
    none,
    sym,

    pub fn atom(k: Kind) bool {
        return k != .array;
    }

    pub fn numeric(k: Kind) bool {
        return switch (k) {
            .num, .byte, .char => true,
            .sym, .array, .none => false,
        };
    }

    pub fn promote(a: Kind, x: Kind) Kind {
        std.debug.assert(a.numeric() and x.numeric());
        if (a == .char or x == .char) return .char;
        if (a == .num or x == .num) return .num;
        return .byte;
    }

    pub const Into = Cell.To;
};

pub const Data = extern union {
    num: f64,
    byte: u8,
    char: u32,
    sym: u32,
    array: *align(8) Array.Header,
};

const Cell = @This();
const std = @import("std");
const sbl = @import("sbl");
const builtin = @import("builtin");
const Array = sbl.Array;
const Err = sbl.RuntimeError;
