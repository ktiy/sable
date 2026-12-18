pub fn prim1(comptime Op: type) PrimFn {
    return struct {
        pub fn run(m: MachinePtr) void {
            const x = m.pop();
            const y = apply1(Op, m, x);
            m.push(y);
        }
    }.run;
}

pub fn prim2(comptime Op: type) PrimFn {
    return struct {
        pub fn run(m: MachinePtr) void {
            const x = m.pop();
            const a = m.pop();
            const y = apply(Op, m, a, x);
            m.push(y);
        }
    }.run;
}

pub fn arith1(comptime F: type) PrimFn {
    return prim1(struct {
        pub fn out(comptime k: Cell.Kind) Cell.Kind {
            return k;
        }
        pub inline fn call(m: MachinePtr, comptime k: Cell.Kind, x: k.Into()) k.Into() {
            return switch (k) {
                .num => F.f(m, x),
                .byte => F.b(m, x),
                .char => F.c(m, x),
                else => unreachable,
            };
        }
    });
}

pub fn arith(comptime F: type) PrimFn {
    return prim2(struct {
        pub fn out(comptime k: Cell.Kind) Cell.Kind {
            return k;
        }
        pub inline fn call(m: MachinePtr, comptime k: Cell.Kind, a: k.Into(), x: k.Into()) k.Into() {
            return switch (k) {
                .num => F.ff(m, a, x),
                .byte => F.bb(m, a, x),
                .char => F.cc(m, a, x),

                else => unreachable,
            };
        }
    });
}

pub fn cmp(comptime F: type) PrimFn {
    return prim2(struct {
        pub fn out(comptime _: Cell.Kind) Cell.Kind {
            return .num;
        }
        pub inline fn sym(m: MachinePtr, x: sbl.Cell, y: sbl.Cell) Cell.To(.num) {
            if (!@hasDecl(F, "sym")) {
                m.throw(.type);
                return 0;
            }
            return if (F.sym(x, y)) 1 else 0;
        }
        pub inline fn call(_: MachinePtr, comptime k: Cell.Kind, a: k.Into(), x: k.Into()) Cell.To(.num) {
            return if (F.cmp(a, x)) 1 else 0;
        }
    });
}

fn apply1(comptime Op: type, m: MachinePtr, x: Cell) Cell {
    return apply1_e(Op, m, x) catch {
        x.release(m.gpa);
        m.throw(.oom);
        return .none();
    };
}

fn apply(comptime Op: type, m: MachinePtr, a: Cell, x: Cell) Cell {
    return apply_e(Op, m, a, x) catch |e| {
        a.release(m.gpa);
        x.release(m.gpa);
        switch (e) {
            error.OutOfMemory => m.throw(.oom),
            error.Rank => m.throw(.rank),
            error.Shape => m.throw(.shape),
            error.NotYetImplemented => m.throw(.nyi),
        }
        return .none();
    };
}

fn apply1_e(comptime Op: type, m: MachinePtr, x: Cell) E!Cell {
    if (x.empty()) return x;
    if (x.atom()) return apply1_a(Op, m, x);

    return switch (kind_elem(x)) {
        inline .num, .byte, .char => |k| apply1_homo(Op, m, x, k),
        else => apply1_het(Op, m, x),
    };
}

fn apply_e(comptime Op: type, m: MachinePtr, a: Cell, x: Cell) E!Cell {
    if (a.empty() or x.empty()) {
        x.release(m.gpa);
        return a;
    }

    if (a.atom() and x.atom())
        return apply_aa(Op, m, a, x);

    return switch (kind_elem(a)) {
        inline .num, .byte, .char => |ak| switch (kind_elem(x)) {
            inline .num, .byte, .char => |xk| apply_homo(Op, m, a, ak, x, xk),
            else => apply_het(Op, m, a, x),
        },
        else => apply_het(Op, m, a, x),
    };
}

fn apply1_a(comptime Op: type, m: MachinePtr, x: Cell) Cell {
    return switch (x.k) {
        inline .num, .byte, .char => |k| from(
            Op.out(k),
            Op.call(m, k, x.coerce(k)),
        ),
        .sym => {
            m.throw(.type);
            return .none();
        },
        else => unreachable,
    };
}

fn apply_aa(comptime Op: type, m: MachinePtr, a: Cell, x: Cell) Cell {
    if (a.is_sym() or x.is_sym()) {
        if (@hasDecl(Op, "sym")) {
            return .num(Op.sym(m, a, x));
        } else {
            m.throw(.type);
            return .none();
        }
    }

    return switch (a.promote(x)) {
        inline .num, .byte, .char => |k| from(
            Op.out(k),
            Op.call(m, k, a.coerce(k), x.coerce(k)),
        ),
        else => unreachable,
    };
}

fn apply1_homo(
    comptime Op: type,
    m: MachinePtr,
    x: Cell,
    comptime k: Cell.Kind,
) E!Cell {
    const out_k = comptime Op.out(k);
    const out_arr_k = comptime @field(A.Kind, @tagName(out_k));
    const arr = x.into(.array);

    const in_place = arr.ty() == out_arr_k and arr.unique() != null;
    const out = if (in_place) arr.unique().? else try A.init(m.gpa, arr.shape(), out_arr_k);

    const xs = slice_const(k, arr);
    const out_s = slice(out_k, out);
    for (out_s, xs) |*o, v| o.* = Op.call(m, k, v);

    if (!in_place) arr.release(m.gpa);
    return .array(out.freeze());
}

fn apply1_het(
    comptime Op: type,
    m: MachinePtr,
    x: Cell,
) E!Cell {
    const arr = x.into(.array);
    const out = try A.init(m.gpa, arr.shape(), .any);
    errdefer out.deinit(m.gpa);

    for (out.items(.any), 0..) |*elem, i| {
        const v = arr.get(i).dupe();
        elem.* = apply1_e(Op, m, v) catch |e| {
            v.release(m.gpa);
            return e;
        };
    }

    arr.release(m.gpa);
    const ret = try out.downcast(m.gpa);
    return .array(ret.freeze());
}

fn apply_homo(
    comptime Op: type,
    m: MachinePtr,
    a: Cell,
    comptime ak: Cell.Kind,
    x: Cell,
    comptime xk: Cell.Kind,
) E!Cell {
    const k = comptime ak.promote(xk);
    const out_k = comptime Op.out(k);
    const out_arr_k = comptime @field(A.Kind, @tagName(out_k));
    const p = try plan(a, x, out_arr_k);

    const in_place = p.gt.ty() == out_arr_k and p.gt.unique() != null;
    const out = if (in_place) p.gt.unique().? else try A.init(m.gpa, p.gt.shape(), out_arr_k);

    if (p.a_is_gt) {
        var atom_buf: [1]xk.Into() = undefined;
        const as = slice_const(ak, a.into(.array));
        const xs = elems(xk, x, &atom_buf);
        const out_s = slice(out_k, out);
        broadcast(Op, m, k, ak, xk, true, out_s, as, xs, p.rep);
    } else {
        var atom_buf: [1]ak.Into() = undefined;
        const as = elems(ak, a, &atom_buf);
        const xs = slice_const(xk, x.into(.array));
        const out_s = slice(out_k, out);
        broadcast(Op, m, k, xk, ak, false, out_s, xs, as, p.rep);
    }

    if (!in_place) p.gt.release(m.gpa);
    if (p.lt) |lt| lt.release(m.gpa);
    return .array(out.freeze());
}

fn apply_het(
    comptime Op: type,
    m: MachinePtr,
    a: Cell,
    x: Cell,
) E!Cell {
    const p = try plan(a, x, null);
    const atom = if (p.a_is_gt) x else a;

    const out = try A.init(m.gpa, p.gt.shape(), .any);
    errdefer out.deinit(m.gpa);

    for (out.items(.any), 0..) |*elem, i| {
        const gt = p.gt.get(i);
        const lt = if (p.lt) |l| l.get(i / p.rep) else atom;
        const avr, const xvr = if (p.a_is_gt) .{ gt, lt } else .{ lt, gt };
        const av, const xv = .{ avr.dupe(), xvr.dupe() };

        elem.* = apply_e(Op, m, av, xv) catch |e| {
            av.release(m.gpa);
            xv.release(m.gpa);
            return e;
        };
    }

    p.gt.release(m.gpa);
    if (p.lt) |lt| lt.release(m.gpa);
    const ret = try out.downcast(m.gpa);
    return .array(ret.freeze());
}

fn broadcast(
    comptime Op: type,
    m: MachinePtr,
    comptime k: Cell.Kind,
    comptime gt_k: Cell.Kind,
    comptime lt_k: Cell.Kind,
    comptime gt_left: bool,
    noalias xs: []Op.out(k).Into(),
    noalias gts: []const gt_k.Into(),
    noalias lts: []const lt_k.Into(),
    rep: usize,
) void {
    if (rep == 1) {
        for (xs, gts, lts) |*elem, gt, lt| {
            const g = lift(gt_k, k, gt);
            const l = lift(lt_k, k, lt);
            elem.* = if (gt_left) Op.call(m, k, g, l) else Op.call(m, k, l, g);
        }
        return;
    }

    for (lts, 0..) |lt, j| {
        const l = lift(lt_k, k, lt);
        const i = j * rep;
        for (xs[i..][0..rep], gts[i..][0..rep]) |*elem, gt| {
            const g = lift(gt_k, k, gt);
            elem.* = if (gt_left) Op.call(m, k, g, l) else Op.call(m, k, l, g);
        }
    }
}

const Plan = struct {
    gt: A,
    lt: ?A,
    a_is_gt: bool,
    rep: usize,
};

fn plan(a: Cell, x: Cell, out_k: ?A.Kind) E!Plan {
    var a_is_gt: bool = undefined;
    var gt: A = undefined;
    var lt: ?A = undefined;

    if (a.atom()) {
        a_is_gt = false;
        gt = x.into(.array);
        lt = null;
    } else if (x.atom()) {
        a_is_gt = true;
        gt = a.into(.array);
        lt = null;
    } else {
        const aa, const xa = .{ a.into(.array), x.into(.array) };
        a_is_gt = if (aa.ra() != xa.ra())
            aa.ra() > xa.ra()
        else
            reusable(aa, out_k) and !reusable(xa, out_k);
        gt, lt = if (a_is_gt) .{ aa, xa } else .{ xa, aa };
    }

    const gt_sh = gt.shape();
    const lt_sh = if (lt) |p| p.shape() else &.{};
    const rs = lt_sh.len;

    if (rs > gt_sh.len or !std.mem.eql(i64, gt_sh[0..rs], lt_sh))
        return E.Shape;

    var rep: usize = 1;
    for (gt_sh[rs..]) |dim|
        rep *= @intCast(dim);

    return .{ .gt = gt, .lt = lt, .a_is_gt = a_is_gt, .rep = rep };
}

fn reusable(arr: A, out_k: ?A.Kind) bool {
    return out_k != null and arr.ty() == out_k.? and arr.refc() == 1;
}

fn kind_elem(x: Cell) Cell.Kind {
    return switch (x.k) {
        .array => switch (x.into(.array).ty()) {
            .any => .array,
            .num => .num,
            .byte => .byte,
            .char => .char,
        },
        else => x.k,
    };
}

inline fn lift(comptime t: Cell.Kind, comptime u: Cell.Kind, x: t.Into()) u.Into() {
    if (comptime t == u) return x;
    return from(t, x).coerce(u);
}

inline fn from(comptime k: Cell.Kind, x: k.Into()) Cell {
    return switch (k) {
        .num => .num(x),
        .byte => .byte(x),
        .char => .char(x),
        else => unreachable,
    };
}

fn slice_const(comptime k: Cell.Kind, a: A) []const k.Into() {
    return a.payload().data(k.Into());
}

fn slice(comptime k: Cell.Kind, m: A.Mutable) []k.Into() {
    return m.arr.payload().data(k.Into());
}

fn elems(comptime k: Cell.Kind, x: Cell, buf: *[1]k.Into()) []const k.Into() {
    if (x.is_array()) {
        return slice_const(k, x.into(.array));
    } else {
        buf[0] = x.into(k);
        return buf;
    }
}

const std = @import("std");
const sbl = @import("sbl");
const Cell = sbl.Cell;
const MachinePtr = *sbl.Machine;
const PrimFn = sbl.primitives.PrimFn;
const A = sbl.Array;
const E = error{
    OutOfMemory,
    Rank,
    Shape,
    NotYetImplemented,
};
