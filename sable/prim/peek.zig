pub fn run(m: *sbl.Machine) void {
    run_e(m) catch |e| switch (e) {
        E.OutOfMemory => m.throw(.oom),
    };
}

// a x -- a[x]
fn run_e(m: *sbl.Machine) !void {
    const x = m.pop();
    const a = m.pop();

    defer x.release(m.gpa);
    defer a.release(m.gpa);

    if (x.empty() or a.empty()) return m.push(.none());
    if (a.atom()) return m.throw(.rank);

    const arr = a.into(.array);
    const sh = arr.shape();
    const n: usize = @intCast(sh[0]);

    const xs: ?sbl.Array = if (x.is_array()) x.into(.array) else null;

    if (xs == null and sh.len == 1) {
        if (n == 0) {
            return m.throw(.bounds);
        }
        const p, const b = pick(x, n, @floatFromInt(n));
        if (b == 1) {
            return m.throw(.bounds);
        }
        const elem = arr.get(p);
        return m.push(elem.dupe());
    }

    if (xs) |s| if (s.ty() == .any) {
        for (s.items(.any)) |c| {
            if (!c.atom()) return m.throw(.nyi);
        }
    };

    const xsh: []const Dim = if (xs) |s| s.shape() else &.{};
    const rest = sh[1..];
    const rank = xsh.len + rest.len;

    var out_sh: [std.math.maxInt(u8)]Dim = undefined;
    if (rank > out_sh.len) return m.throw(.rank);

    @memcpy(out_sh[0..xsh.len], xsh);
    @memcpy(out_sh[xsh.len..][0..rest.len], rest);

    var stride: usize = 1;
    for (rest) |dim| stride *= @intCast(dim);

    const ret = try sbl.Array.init(m.gpa, out_sh[0..rank], arr.ty());

    switch (arr.ty()) {
        inline else => |k| {
            const dst = ret.items(k);
            const ok = gather(dst, arr.items(k), xs, x, n, stride);
            if (ok and k == .any) for (dst) |c| {
                _ = c.dupe();
            };

            if (!ok) {
                ret.deinit(m.gpa);
                return m.throw(.bounds);
            }
        },
    }

    m.push(.array(ret.freeze()));
}

fn gather(
    dst: anytype,
    src: anytype,
    xs: ?sbl.Array,
    x: sbl.Cell,
    n: usize,
    stride: usize,
) bool {
    if (xs) |s| {
        switch (s.ty()) {
            inline else => |k| return gather_ix(dst, src, s.items(k), n, stride),
        }
    }
    const one: []const sbl.Cell = (&x)[0..1];
    return gather_ix(dst, src, one, n, stride);
}

fn gather_ix(dst: anytype, src: anytype, ixs: anytype, n: usize, stride: usize) bool {
    if (n == 0) return ixs.len == 0;

    return gather_loop(dst, src, ixs, n, stride);
}

fn gather_loop(
    dst: anytype,
    src: anytype,
    ixs: anytype,
    n: usize,
    stride: usize,
) bool {
    @setRuntimeSafety(false);

    const nf: f64 = @floatFromInt(n);
    var bad: u1 = 0;

    if (stride == 1) {
        for (ixs, dst) |ix, *d| {
            const p, const b = pick(ix, n, nf);
            bad |= b;
            d.* = src[p];
        }
    } else {
        for (ixs, 0..) |ix, j| {
            const p, const b = pick(ix, n, nf);
            bad |= b;
            @memcpy(dst[j * stride ..][0..stride], src[p * stride ..][0..stride]);
        }
    }

    return bad == 0;
}

const Pick = struct { usize, u1 };

inline fn pick(x: anytype, n: usize, nf: f64) Pick {
    const T = @TypeOf(x);

    if (T == sbl.Cell) {
        return switch (x.k) {
            .num => pick_atom(x.into(.num), n, nf),
            .byte => pick_atom(x.into(.byte), n, nf),
            .char => pick_atom(x.into(.char), n, nf),
            else => .{ 0, 1 },
        };
    }

    return pick_atom(x, n, nf);
}

inline fn pick_atom(x: anytype, n: usize, nf: f64) Pick {
    const T = @TypeOf(x);

    if (T == f64) {
        const ok: u1 = @intFromBool(x >= 0) & @intFromBool(x < nf);
        const c: f64 = if (ok == 1) x else 0.0;
        return .{ @intFromFloat(c), ~ok };
    }

    const i: usize = x;
    return .{ @min(i, n - 1), @intFromBool(i >= n) };
}

const std = @import("std");
const sbl = @import("sbl");
const Dim = sbl.Array.Dim;
const E = error{
    OutOfMemory,
};
