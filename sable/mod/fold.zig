// TODO: higher rank arrays should work leading-axis
pub fn run(m: *sbl.Machine, f: usize) void {
    const x = m.pop();
    if (x.atom()) return m.push(x);

    const arr = x.into(.array);
    defer arr.release(m.gpa);

    run_g(m, f, arr);
}

pub fn run_p(m: *sbl.Machine, f: sbl.primitives.Prim) void {
    const x = m.pop();
    if (x.atom()) return m.push(x);

    const arr = x.into(.array);
    defer arr.release(m.gpa);

    switch (f) {
        inline .add,
        .sub,
        .mul,
        .min,
        .max,
        => |q| switch (arr.ty()) {
            inline .num,
            .byte,
            .char,
            => |k| {
                const r = fold(q, k, m, arr) catch {
                    m.throw(.oom);
                    return;
                };
                m.push(r);
                return;
            },
            .any => {},
        },
        else => {},
    }

    run_g(m, sbl.primitives.run(f), arr);
}

fn run_g(m: *sbl.Machine, f: anytype, arr: sbl.Array) void {
    // TODO: maybe runtime error instead lol
    std.debug.assert(arr.sz() >= 0);

    const zero = arr.get(0);
    m.push(zero.dupe());
    for (1..arr.sz()) |i| {
        const elem = arr.get(i);
        m.push(elem.dupe());
        if (!m.invoke(f)) return;
    }
}

fn fold(
    comptime q: sbl.primitives.Prim,
    comptime k: sbl.Array.Kind,
    m: *sbl.Machine,
    arr: sbl.Array,
) !sbl.Cell {
    const Op = arith.Op(q);
    const xs = arr.items(k);

    var acc = xs[0];
    for (xs[1..]) |v| acc = step(Op, k, m, acc, v);
    return cell(k, acc);
}

inline fn step(comptime Op: type, comptime k: sbl.Array.Kind, m: *sbl.Machine, a: k.Type(), x: k.Type()) k.Type() {
    return switch (k) {
        .num => Op.ff(m, a, x),
        .byte => Op.bb(m, a, x),
        .char => Op.cc(m, a, x),
        .any => unreachable,
    };
}

inline fn cell(comptime k: sbl.Array.Kind, v: k.Type()) sbl.Cell {
    return switch (k) {
        .num => .num(v),
        .byte => .byte(v),
        .char => .char(v),
        .any => unreachable,
    };
}

const std = @import("std");
const sbl = @import("sbl");
const arith = @import("../prim/arith.zig");
