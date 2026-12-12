header: *align(8) Header,

pub const Dim = i64;

pub const Header = extern struct {
    kind: Kind = .any,
    rank: u8,
    refc: u32,
    len: usize,

    comptime {
        assert(@sizeOf(Header) % 8 == 0);
    }

    // payload():
    // .shape(): [rank]Dim,
    // .data():  [len]T,
    pub fn payload(self: *Header) Payload {
        const base: [*]Header = @ptrCast(self);
        const ptr: [*]u8 = @ptrCast(base + 1);
        return .{
            .rank = self.rank,
            .len = self.len,
            .ptr = ptr,
        };
    }
};

pub const Mutable = struct {
    arr: Array,

    pub const init = Array.init;

    pub fn freeze(self: Mutable) Array {
        return self.arr;
    }

    pub fn deinit(self: Mutable, gpa: std.mem.Allocator) void {
        self.arr.release(gpa);
    }

    /// every element should be moved out first
    pub fn free_buf(self: Mutable, gpa: std.mem.Allocator) void {
        self.arr.free_buf(gpa);
    }

    pub fn get(self: Mutable, i: usize) Cell {
        return self.arr.get(i);
    }

    pub fn items(m: Mutable, comptime k: Kind) []k.Type() {
        assert(m.arr.ty() == k);
        return @constCast(m.arr.items(k));
    }

    pub fn downcast(self: Mutable, gpa: std.mem.Allocator) !Mutable {
        if (!self.arr.is_any()) return self;

        const cells = self.items(.any);
        if (cells.len == 0) return self;

        const k = cells[0].k;
        for (cells) |c| if (c.k != k) return self;

        const out_k: Array.Kind = switch (k) {
            .num => .num,
            .byte => .byte,
            .char => .char,
            else => return self,
        };

        const out = try Array.init(gpa, self.shape(), out_k);
        switch (k) {
            .num => for (out.items(.num), cells) |*elem, x| {
                elem.* = x.into(.num);
            },
            .byte => for (out.items(.byte), cells) |*elem, x| {
                elem.* = x.into(.byte);
            },
            .char => for (out.items(.char), cells) |*elem, x| {
                elem.* = x.into(.char);
            },
            else => unreachable,
        }

        self.arr.free_buf(gpa);
        return out;
    }

    pub fn shrink(self: Mutable, gpa: std.mem.Allocator, len: usize) !Mutable {
        const h = self.arr.header;
        assert(h.rank == 1);
        assert(len <= h.len);

        // Release extra items in array
        if (self.ty() == .any) {
            for (self.items(.any)[len..]) |*x| {
                x.release(gpa);
                x.* = .num(0);
            }
        }

        const old_z = total_size(h.kind, h.rank, h.len);
        const new_z = total_size(h.kind, h.rank, len);
        const old_buf: [*]align(8) u8 = @ptrCast(h);
        const new = try gpa.realloc(old_buf[0..old_z], new_z);

        const nh: *align(8) Header = @ptrCast(new.ptr);
        nh.len = len;
        nh.payload().shape()[0] = @intCast(len);
        return .{ .arr = .{ .header = nh } };
    }

    pub fn ty(m: Mutable) Kind {
        return m.arr.ty();
    }
    pub fn ra(m: Mutable) u8 {
        return m.arr.ra();
    }
    pub fn sz(m: Mutable) usize {
        return m.arr.sz();
    }
    pub fn shape(m: Mutable) []i64 {
        return m.arr.shape();
    }
};

pub fn init(
    gpa: std.mem.Allocator,
    sh: []const Dim,
    kind: Kind,
) !Array.Mutable {
    assert(sh.len <= std.math.maxInt(u8));

    const rank: u8 = @truncate(sh.len);
    var len: usize = 1;
    for (sh) |dim| len *= @intCast(dim);

    const total = total_size(kind, rank, len);
    const buf = try gpa.alignedAlloc(u8, .@"8", total);

    const h: *align(8) Header = @ptrCast(buf.ptr);
    h.kind = kind;
    h.rank = rank;
    h.refc = 1;
    h.len = len;

    for (h.payload().shape(), sh) |*dst, dim| {
        dst.* = dim;
    }

    const ptr: Array = .{ .header = h };
    const mut: Array.Mutable = .{ .arr = ptr };
    if (kind == .any) @memset(mut.items(.any), .num(0));

    return mut;
}

pub fn free_buf(self: Array, gpa: std.mem.Allocator) void {
    const kind = self.header.kind;
    const len = self.header.len;
    const rank = self.header.rank;
    const size = total_size(kind, rank, len);
    const buf: [*]align(8) u8 = @ptrCast(self.header);

    gpa.free(buf[0..size]);
}

/// copy on write if `ref_count` > 1
pub fn mutable(self: Array, gpa: std.mem.Allocator) !Mutable {
    if (self.unique()) |m| return m;

    const kind = self.ty();
    const clone = try Array.init(gpa, self.shape(), kind);
    switch (kind) {
        .any => Cell.copy_own(clone.items(.any), self.items(.any)),
        inline else => |k| @memcpy(clone.items(k), self.items(k)),
    }

    self.release(gpa);
    return clone;
}

pub fn unique(self: Array) ?Mutable {
    return if (self.refc() == 1) .{ .arr = self } else null;
}

pub fn iter(self: Array) sbl.ArrayIterator {
    return .init(self);
}

pub fn ref(self: Array) Array {
    const rc = &self.header.refc;
    assert(rc.* != 0 and rc.* != std.math.maxInt(u32));
    rc.* += 1;
    return self;
}

pub fn release(self: Array, gpa: std.mem.Allocator) void {
    const rc = &self.header.refc;
    assert(rc.* != 0);
    rc.* -= 1;
    if (rc.* != 0) return;

    if (self.is_any()) for (self.items(.any)) |x| x.release(gpa);
    self.free_buf(gpa);
}

pub fn flat_index(self: Array, is: []const usize) usize {
    const sh = self.header.payload().shape();
    var offset: usize = 0;
    var stride: usize = 1;
    var i: usize = self.header.rank;
    while (i > 0) {
        i -= 1;
        const dim = sh[i];
        offset += is[i] * stride;
        std.debug.assert(dim >= 0);
        stride *= @intCast(dim);
    }
    return offset;
}

pub fn items(self: Array, comptime k: Kind) []const k.Type() {
    assert(self.ty() == k);
    return self.header.payload().data(k.Type());
}

pub fn any_slice(self: Array) []Cell {
    return self.header.payload().data(Cell);
}

pub fn num_slice(self: Array) []f64 {
    return self.header.payload().data(f64);
}

pub fn byte_slice(self: Array) []u8 {
    return self.header.payload().data(u8);
}

pub fn char_slice(self: Array) []u32 {
    return self.header.payload().data(u32);
}

pub fn is_any(self: Array) bool {
    return self.header.kind == .any;
}

fn total_size(k: Kind, rank: u8, len: usize) usize {
    const header_size = @sizeOf(Header);
    const shape_size = @as(usize, rank) * @sizeOf(Dim);
    const array_size = k.array_size(len);
    return header_size + shape_size + array_size;
}

pub fn payload(self: Array) Payload {
    return self.header.payload();
}

pub fn ty(self: Array) Kind {
    return self.header.kind;
}

pub fn ra(self: Array) u8 {
    return self.header.rank;
}

pub fn refc(self: Array) u32 {
    return self.header.refc;
}

pub fn sz(self: Array) usize {
    return self.header.len;
}

pub fn shape(self: Array) []i64 {
    return self.payload().shape();
}

pub fn get(self: Array, i: usize) Cell {
    switch (self.header.kind) {
        .any => return self.any_slice()[i],
        .num => return .num(self.num_slice()[i]),
        .byte => return .byte(self.byte_slice()[i]),
        .char => return .char(self.char_slice()[i]),
    }
}

pub fn get_own(self: Array, i: usize) Cell {
    return self.get(i).dupe();
}

pub const Kind = enum(u8) {
    any,
    num,
    byte,
    char,

    pub fn Type(comptime self: Kind) type {
        return switch (self) {
            .any => Cell,
            .num => f64,
            .byte => u8,
            .char => u32,
        };
    }

    pub fn homo(kind: sbl.Cell.Kind) Kind {
        return switch (kind) {
            .num => .num,
            .byte => .byte,
            .char => .char,
            else => unreachable,
        };
    }

    pub fn array_size(self: Kind, len: usize) usize {
        return switch (self) {
            .any => len * @sizeOf(Cell),
            .num => len * @sizeOf(f64),
            .byte => len * @sizeOf(u8),
            .char => len * @sizeOf(u32),
        };
    }
};

pub const Payload = struct {
    rank: u8,
    len: usize,
    ptr: [*]u8,

    pub fn shape(self: Payload) []Dim {
        return self.shape_ptr()[0..self.rank];
    }

    pub fn data(self: Payload, comptime T: type) []T {
        const base: [*]T = @ptrCast(@alignCast(self.data_ptr()));
        return base[0..self.len];
    }

    pub fn shape_ptr(self: Payload) [*]Dim {
        return @ptrCast(@alignCast(self.ptr));
    }

    pub fn data_ptr(self: Payload) [*]u8 {
        return self.ptr + (self.rank * @sizeOf(Dim));
    }
};

test "array release" {
    const gpa = std.testing.allocator;
    const m = try Array.init(gpa, &.{ 2, 2 }, .any);
    const a = m.freeze();
    defer a.release(gpa);

    try std.testing.expectEqual(a.header.rank, 2);
    try std.testing.expectEqual(a.header.refc, 1);
}

test "array refc" {
    const gpa = std.testing.allocator;
    const m = try Array.init(gpa, &.{4}, .any);
    const a = m.freeze();

    const b = a.ref();
    try std.testing.expectEqual(a.header.refc, 2);

    b.release(gpa);
    try std.testing.expectEqual(a.header.refc, 1);

    a.release(gpa);
}

test "array release nested" {
    const gpa = std.testing.allocator;

    const y = try Array.init(gpa, &.{2}, .any);
    const x = try Array.init(gpa, &.{2}, .any);
    x.items(.any)[1] = .array(y.freeze());

    x.freeze().release(gpa);
}

test "array flat_index" {
    const gpa = std.testing.allocator;
    const sh = [_]i64{ 2, 2 };

    const m = try Array.init(gpa, &sh, .any);
    const a = m.freeze();
    defer a.release(gpa);

    try std.testing.expectEqual(@as(usize, 0), a.flat_index(&.{ 0, 0 }));
    try std.testing.expectEqual(@as(usize, 1), a.flat_index(&.{ 0, 1 }));
    try std.testing.expectEqual(@as(usize, 2), a.flat_index(&.{ 1, 0 }));
    try std.testing.expectEqual(@as(usize, 3), a.flat_index(&.{ 1, 1 }));
}

test "array cow" {
    const gpa = std.testing.allocator;

    var x = try Array.init(gpa, &[_]i64{3}, .num);
    for (x.items(.num), 0..) |*elem, i| {
        elem.* = @floatFromInt(i);
    }

    const a = x.freeze();
    const b = a.ref();
    try std.testing.expect(b.unique() == null);

    const m = try b.mutable(gpa);
    try std.testing.expect(a.header != m.arr.header);
    try std.testing.expectEqual(1, a.refc());

    m.items(.num)[2] = 9;
    try std.testing.expectEqual(9, m.items(.num)[2]);
    try std.testing.expectEqual(2, a.items(.num)[2]);

    const h = m.arr.header;
    const d = try m.freeze().mutable(gpa);
    try std.testing.expect(d.arr.header == h);

    a.release(gpa);
    d.deinit(gpa);
}

const Array = @This();
const std = @import("std");
const sbl = @import("sbl");
const assert = std.debug.assert;
const Cell = sbl.Cell;
