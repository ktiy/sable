pub fn run(m: *sbl.Machine, f: usize) void {
    run_g(m, f);
}

pub fn run_p(m: *sbl.Machine, p: sbl.primitives.Prim) void {
    run_g(m, sbl.primitives.run(p));
}

pub fn run2(m: *sbl.Machine, f: usize) void {
    run2_g(m, f) catch |e| m.throw(.from(e));
}

pub fn run2_p(m: *sbl.Machine, p: sbl.primitives.Prim) void {
    run2_g(m, sbl.primitives.run(p)) catch |e| m.throw(.from(e));
}

fn run_g(m: *sbl.Machine, f: anytype) void {
    const x = m.pop();
    if (x.atom()) {
        m.push(x);
        _ = m.invoke(f);
        return;
    }

    const arr = x.into(.array);
    defer arr.release(m.gpa);

    const n = arr.sz();
    if (n == 0) {
        m.push(.none());
        return;
    }

    switch (arr.ty()) {
        inline else => |k| each(m, f, arr, k),
    }
}

fn run2_g(m: *sbl.Machine, f: anytype) !void {
    const x = m.pop();
    const a = m.pop();

    defer x.release(m.gpa);
    defer a.release(m.gpa);

    if (a.empty() or x.empty()) return m.push(.none());

    if (a.atom() and x.atom()) {
        m.push(a);
        m.push(x);
        _ = m.invoke(f);
        return;
    }

    const src_sh_cell = if (a.is_array()) a else x;
    const src_sh = src_sh_cell.into(.array);
    if (a.is_array() and x.is_array()) {
        const a_sh = a.into(.array).shape();
        const x_sh = x.into(.array).shape();
        // TODO: leading axis broadcasting ?
        if (!std.mem.eql(i64, a_sh, x_sh)) return Err.Shape;
    }

    const n = src_sh.sz();
    if (n == 0) return m.push(.none());

    const p = m.dat_p;
    m.push(a.get_unchecked(0));
    m.push(x.get_unchecked(0));
    if (!m.invoke(f)) return;

    // skip 2 -- 0
    if (p == m.dat_p) {
        for (1..n) |i| {
            m.push(a.get_unchecked(i));
            m.push(x.get_unchecked(i));
            if (!m.invoke(f)) return;
        }
        return;
    }

    // 2 -- 1
    const y0 = m.pop();
    errdefer y0.release(m.gpa);

    var out = Buf.init(m.gpa, src_sh.shape(), y0) orelse return Err.OutOfMemory;
    if (!out.put(m.gpa, 0, y0)) return Err.OutOfMemory;

    for (1..n) |i| {
        m.push(a.get_unchecked(i));
        m.push(x.get_unchecked(i));
        if (!m.invoke(f)) return out.abort(m.gpa, i);
        if (!out.put(m.gpa, i, m.pop())) {
            out.abort(m.gpa, i);
            return Err.OutOfMemory;
        }
    }

    const ret = out.finish(m) orelse return Err.OutOfMemory;
    m.push(.array(ret));
}

fn each(
    m: *sbl.Machine,
    f: anytype,
    arr: sbl.Array,
    comptime k: sbl.Array.Kind,
) void {
    const src = arr.items(k);

    const p = m.dat_p;
    m.push(elem(k, src[0]));
    if (!m.invoke(f)) return;

    // nilad
    if (p == m.dat_p) {
        for (src[1..]) |v| {
            m.push(elem(k, v));
            if (!m.invoke(f)) return;
        }
        return;
    }

    // monad
    const y0 = m.pop();
    var out = Buf.init(m.gpa, arr.shape(), y0) orelse {
        y0.release(m.gpa);
        return m.throw(.oom);
    };
    if (!out.put(m.gpa, 0, y0)) return m.throw(.oom);

    for (src[1..], 1..) |v, i| {
        m.push(elem(k, v));
        if (!m.invoke(f)) return out.abort(m.gpa, i);
        if (!out.put(m.gpa, i, m.pop())) {
            out.abort(m.gpa, i);
            return m.throw(.oom);
        }
    }

    const ret = out.finish(m) orelse return m.throw(.oom);
    m.push(.array(ret));
}

inline fn elem(comptime k: sbl.Array.Kind, x: k.Type()) sbl.Cell {
    return switch (k) {
        .num => .num(x),
        .byte => .byte(x),
        .char => .char(x),
        .any => x.dupe(),
    };
}

// start typed and only widen if later results don't match
const Buf = struct {
    buf: sbl.Array.Mutable,

    fn init(gpa: std.mem.Allocator, sh: []const sbl.Array.Dim, y0: sbl.Cell) ?Buf {
        const kind = ty(y0) orelse .any;
        const buf = sbl.Array.init(gpa, sh, kind) catch return null;
        return .{ .buf = buf };
    }

    fn put(o: *Buf, gpa: std.mem.Allocator, i: usize, y: sbl.Cell) bool {
        switch (o.buf.ty()) {
            inline .num, .byte, .char => |k| {
                const ck = comptime cell_ty(k);
                if (y.k == ck) {
                    o.buf.items(k)[i] = y.into(ck);
                    return true;
                }
                o.widen(gpa, i) catch {
                    y.release(gpa);
                    return false;
                };
                o.buf.items(.any)[i] = y;
                return true;
            },
            .any => {
                o.buf.items(.any)[i] = y;
                return true;
            },
        }
    }

    fn widen(o: *Buf, gpa: std.mem.Allocator, i: usize) !void {
        const old = o.buf;
        const new = try sbl.Array.init(gpa, old.shape(), .any);
        const dst = new.items(.any);

        switch (old.ty()) {
            inline .num, .byte, .char => |k| {
                for (old.items(k)[0..i], dst[0..i]) |x, *d| {
                    d.* = elem(k, x);
                }
            },
            .any => unreachable,
        }

        old.free_buf(gpa);
        o.buf = new;
    }

    fn abort(o: *Buf, gpa: std.mem.Allocator, filled: usize) void {
        if (o.buf.ty() == .any) {
            for (o.buf.items(.any)[0..filled]) |c| c.release(gpa);
        }
        o.buf.free_buf(gpa);
    }

    fn finish(o: *Buf, m: *sbl.Machine) ?sbl.Array {
        if (o.buf.ty() != .any) return o.buf.freeze();
        const ret = o.buf.downcast(m.gpa) catch {
            o.abort(m.gpa, o.buf.sz());
            return null;
        };
        return ret.freeze();
    }

    fn cell_ty(comptime k: sbl.Array.Kind) sbl.Cell.Kind {
        return switch (k) {
            .num => .num,
            .byte => .byte,
            .char => .char,
            .any => unreachable,
        };
    }

    fn ty(c: sbl.Cell) ?sbl.Array.Kind {
        return switch (c.k) {
            .num => .num,
            .byte => .byte,
            .char => .char,
            else => null,
        };
    }
};

const sbl = @import("sbl");
const std = @import("std");
const Err = sbl.Err;
