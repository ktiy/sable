pub fn run(m: *sbl.Machine, f: usize) void {
    run_g(m, f);
}

pub fn run_p(m: *sbl.Machine, f: sbl.primitives.Prim) void {
    run_g(m, sbl.primitives.run(f));
}

fn run_g(m: *sbl.Machine, f: anytype) void {
    const x = m.pop();
    if (x.atom()) return m.push(x);

    const arr = x.into(.array);
    defer arr.release(m.gpa);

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

const std = @import("std");
const sbl = @import("sbl");
