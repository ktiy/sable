pub const Builtin = enum {
    e,
    p,
    pc,
    av,
    w,
    frc,
    frb,
    fls,
    num,
    q,
    refc,
    ty,
};

pub const map = std.StaticStringMap(Builtin).initComptime(&.{
    .{ "av", .av },
    .{ "e", .e },
    .{ "p", .p },
    .{ "pc", .pc },
    .{ "w", .w },
    .{ "frc", .frc },
    .{ "frb", .frb },
    .{ "dir", .fls },
    .{ "num", .num },
    .{ "q", .q },
    .{ "refc", .refc },
    .{ "ty", .ty },
});

pub fn stack_effect(b: Builtin) Stack_Effect {
    return switch (b) {
        .av => .init(0, 1),
        .e => .init(1, 1),
        .p => .init(1, 0),
        .pc => .init(1, 0),
        .w => .init(1, 0),
        .frc => .init(1, 1),
        .frb => .init(1, 1),
        .fls => .init(1, 1),
        .num => .init(1, 1),
        .q => .{ .in = 0, .out = 0, .diverge = true },
        .refc => .init(1, 2),
        .ty => .init(1, 1),
    };
}

pub fn run(m: M, b: Builtin) void {
    return switch (b) {
        .e => echo(m),
        .p => print(m),
        .pc => putc(m),
        .av => av(m),
        .w => w(m),
        .frc => if (builtin.os.tag == .freestanding) nyi(m) else frc(m),
        .frb => if (builtin.os.tag == .freestanding) nyi(m) else frb(m),
        .fls => if (builtin.os.tag == .freestanding) nyi(m) else fls(m),
        .num => num(m),
        .q => q(m),
        .refc => refc(m),
        .ty => ty(m),
    };
}

fn nyi(m: M) void {
    m.throw(.nyi);
}

fn echo(m: M) void {
    const x = m.top();
    m.print("{f}\n", .{x.*});
}

fn print(m: M) void {
    const x = m.pop();
    m.print("{f}", .{x});
}

fn putc(m: M) void {
    const x = m.pop();
    if (x.k != .char) return m.throw(.type);
    const u: u21 = @truncate(x.into(.char));
    m.print("{u}", .{u});
}

fn av(m: M) void {
    const x = m.args;
    m.push(x.dupe());
}

fn w(m: M) void {
    const x = m.pop();
    if (x.atom()) return m.throw(.type);

    const arr = x.into(.array);
    defer arr.release(m.gpa);

    if (arr.ty() != .char) return m.throw(.type);

    for (arr.char_slice()) |cp| {
        const c: u21 = @intCast(cp);
        m.print("{u}", .{c});
    }
}

fn frc(m: M) void {
    const x = m.pop();
    if (x.atom()) return m.throw(.type);

    const arr = x.into(.array);
    defer arr.release(m.gpa);

    if (arr.ty() != .char) return m.throw(.type);

    const fb = file_open_path_u32(m, arr.char_slice()) catch return m.throw(.os);
    defer m.gpa.free(fb);

    const view = std.unicode.Utf8View.init(fb) catch return m.throw(.os);
    var iter = view.iterator();

    // TODO: so much allocating and copying... cries....
    var chars: std.ArrayList(u32) = .empty;
    defer chars.deinit(m.gpa);

    while (iter.nextCodepoint()) |cp| {
        chars.append(m.gpa, cp) catch return m.throw(.oom);
    }

    const len: i64 = @intCast(chars.items.len);
    const ret = sbl.Array.init(m.gpa, &.{len}, .char) catch return m.throw(.oom);
    @memcpy(ret.items(.char), chars.items);

    m.push(.array(ret.freeze()));
}

fn frb(m: M) void {
    const x = m.pop();
    if (x.atom()) return m.throw(.type);

    const arr = x.into(.array);
    defer arr.release(m.gpa);

    if (arr.ty() != .char) return m.throw(.type);

    const fb = file_open_path_u32(m, arr.char_slice()) catch return m.throw(.os);
    defer m.gpa.free(fb);

    const len: i64 = @intCast(fb.len);
    const ret = sbl.Array.init(m.gpa, &.{len}, .byte) catch return m.throw(.oom);
    @memcpy(ret.items(.byte), fb);

    m.push(.array(ret.freeze()));
}

fn fls(m: M) void {
    fls_e(m) catch |e| switch (e) {
        error.OutOfMemory => m.throw(.oom),
        else => m.throw(.os),
    };
}

fn fls_e(m: M) !void {
    const x = m.pop();
    if (x.atom()) return m.throw(.type);

    const arr = x.into(.array);
    defer arr.release(m.gpa);

    if (arr.ty() != .char) return m.throw(.type);

    const path_u32 = arr.char_slice();
    var path_buf: [std.fs.max_path_bytes]u8 = undefined;
    var i: usize = 0;
    for (path_u32) |cp| {
        const c: u21 = @intCast(cp);
        i += try std.unicode.utf8Encode(c, path_buf[i..]);
    }

    const path = path_buf[0..i];
    const cwd = std.Io.Dir.cwd();
    const dir = try cwd.openDir(m.io, path, .{
        .iterate = true,
    });

    var xs: std.ArrayList(sbl.Cell) = .empty;
    defer xs.deinit(m.gpa);

    var it = dir.iterate();
    while (try it.next(m.io)) |ent| {
        const len = try std.unicode.utf8CountCodepoints(ent.name);
        const str = try sbl.Array.init(m.gpa, &.{@intCast(len)}, .char);
        const view = try std.unicode.Utf8View.init(ent.name);
        var utf8 = view.iterator();

        i = 0;
        while (utf8.nextCodepoint()) |cp| : (i += 1) {
            str.items(.char)[i] = cp;
        }

        try xs.append(m.gpa, .array(str.freeze()));
    }

    const ret = try sbl.Array.init(m.gpa, &.{@intCast(xs.items.len)}, .any);
    for (xs.items, 0..) |elem, idx| {
        ret.items(.any)[idx] = elem;
    }

    m.push(.array(ret.freeze()));
}

fn num(m: M) void {
    const x = m.pop();
    if (x.atom()) return m.throw(.type);

    const arr = x.into(.array);
    defer arr.release(m.gpa);

    if (arr.ty() != .char) return m.throw(.type);
    if (arr.ra() != 1) return m.throw(.rank);
    if (arr.sz() >= 252) return m.throw(.domain);

    var buf: [256]u8 = undefined;
    var i: usize = 0;
    for (arr.char_slice()) |cp_32| {
        const cp = std.math.cast(u21, cp_32) orelse return m.throw(.domain);
        if (!std.unicode.utf8ValidCodepoint(cp)) return m.throw(.domain);
        const len = std.unicode.utf8Encode(cp, buf[i..]) catch return m.throw(.domain);
        i += len;
    }

    const n = sbl.Compiler.parse_num(buf[0..i]) orelse return m.throw(.domain);
    m.push(.num(n));
}

fn q(m: M) void {
    if (builtin.os.tag == .freestanding) {
        return m.throw(.os);
    } else {
        m.deinit();
        std.process.exit(1);
    }
}

fn refc(m: M) void {
    const x = m.top().*;
    if (x.atom()) return m.push(.num(0));

    const arr = x.into(.array);
    return m.push(.num(arr.refc()));
}

fn ty(m: M) void {
    const x = m.pop();
    if (x.atom()) return m.push(.sym(m.st.tys.get(x.k)));

    const arr = x.into(.array);
    defer arr.release(m.gpa);

    return m.push(.sym(m.st.atys.get(arr.ty())));
}

fn file_open_path_u32(m: M, path_u32: []const u32) ![]const u8 {
    var path_buf: [std.fs.max_path_bytes]u8 = undefined;
    var i: usize = 0;
    for (path_u32) |cp| {
        const c: u21 = @intCast(cp);
        i += try std.unicode.utf8Encode(c, path_buf[i..]);
    }

    const path = path_buf[0..i];
    const cwd = std.Io.Dir.cwd();
    const bytes = try cwd.readFileAlloc(m.io, path, m.gpa, .limited(10 * 1024 * 1024));
    return bytes;
}

const M = *sbl.Machine;
const Stack_Effect = sbl.bc.StackEffect;

const builtin = @import("builtin");
const std = @import("std");
const sbl = @import("sbl");
