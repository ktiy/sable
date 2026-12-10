pub fn run(m: *sbl.Machine, f: usize) void {
    run_g(m, f);
}

pub fn run_p(m: *sbl.Machine, p: sbl.primitives.Prim) void {
    run_g(m, sbl.primitives.run(p));
}

fn run_g(m: *sbl.Machine, f: anytype) void {
    const x = m.pop();
    if (x.atom()) return m.push(x);

    const arr = x.into(.array);
    defer arr.release(m.gpa);

    // TODO
    std.debug.assert(arr.sz() >= 0);

    const res = sbl.Array.init(m.gpa, arr.shape(), .any) catch return m.throw(.oom);
    var ok = false;
    defer if (!ok) res.deinit(m.gpa);

    var xs = res.items(.any);
    const zero = arr.get(0);
    m.push(zero.dupe());
    xs[0] = zero.dupe();

    for (xs[1..], 1..) |*o, i| {
        const elem = arr.get(i);
        m.push(elem.dupe());
        if (!m.invoke(f)) return;

        const acc = m.top().*;
        o.* = acc.dupe();
    }

    m.pop().release(m.gpa);

    const ret = res.downcast(m.gpa) catch return m.throw(.oom);
    ok = true;

    m.push(.array(ret.freeze()));
}

const std = @import("std");
const sbl = @import("sbl");
