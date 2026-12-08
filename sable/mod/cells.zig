pub fn run(m: *sbl.Machine, f: usize) void {
    run_g(m, f);
}

pub fn run_p(m: *sbl.Machine, f: sbl.primitives.Prim) void {
    run_g(m, sbl.primitives.run(f));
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

    run_e(m, f, arr) catch |e| switch (e) {
        error.Throw => {},
        error.OutOfMemory => m.throw(.oom),
        error.Shape => m.throw(.shape),
    };
}

const E = error{ Throw, Shape, OutOfMemory };

fn run_e(m: *sbl.Machine, f: anytype, arr: sbl.Array) E!void {
    const gpa = m.gpa;
    const sh = arr.shape();
    const any = arr.any_slice();
    const n: usize = @intCast(sh[0]);

    if (n == 0) {
        return m.push(.array(arr.ref()));
    }

    const mc_sh = sh[1..];
    const mc_len = any.len / n;

    var row: ?sbl.Array.Mutable = null;
    defer if (row) |r| r.deinit(gpa);

    var out: ?sbl.Array.Mutable = null;
    errdefer if (out) |o| o.deinit(gpa);

    var sink = false;

    for (0..n) |i| {
        const chunk = any[i * mc_len ..][0..mc_len];

        var cell: sbl.Cell = undefined;
        if (mc_sh.len == 0) {
            retain(chunk[0]);
            cell = chunk[0];
        } else {
            const r = row orelse try sbl.Array.init(gpa, mc_sh, .any);
            for (r.items(.any), chunk) |*d, s| {
                release(m, d.*);
                retain(s);
                d.* = s;
            }
            row = r;
            cell = .array(r.freeze());
        }

        const p = m.dat_p;
        m.push(cell);
        if (!m.invoke(f)) return error.Throw;

        if (row) |r| {
            if (r.arr.refc() != 1) {
                r.arr.release(gpa);
                row = null;
            }
        }

        if (i == 0) sink = (m.dat_p == p);
        if (sink) continue;

        const y = m.pop();
        const ya: ?sbl.Array = if (y.atom()) null else y.into(.array);
        const ys: []const i64 = if (ya) |a| a.shape() else &.{};
        const yl: usize = if (ya) |a| @intCast(a.sz()) else 1;

        if (i == 0) {
            var buf: [256]i64 = undefined;
            buf[0] = @intCast(n);
            @memcpy(buf[1..][0..ys.len], ys);
            out = try sbl.Array.init(gpa, buf[0 .. 1 + ys.len], .any);
        }

        const o = out.?;
        if (!std.mem.eql(i64, ys, o.shape()[1..])) {
            if (ya) |a| a.release(gpa);
            return error.Shape;
        }

        const dst = o.items(.any)[i * yl ..][0..yl];
        if (ya) |a| {
            if (a.unique()) |u| {
                @memcpy(dst, u.items(.any));
                u.free_buf(gpa);
            } else {
                sbl.Cell.copy_own(dst, a.items(.any));
                a.release(gpa);
            }
        } else dst[0] = y;
    }

    if (!sink) m.push(.array(out.?.freeze()));
}

fn retain(x: sbl.Cell) void {
    if (!x.atom()) _ = x.into(.array).ref();
}

fn release(m: *sbl.Machine, x: sbl.Cell) void {
    if (!x.atom()) x.into(.array).release(m.gpa);
}

const sbl = @import("sbl");
const std = @import("std");
