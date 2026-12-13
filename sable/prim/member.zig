///(a x -- z) z = a is member of x?
pub fn run(m: *sbl.Machine) void {
    const x = m.pop();
    const a = m.pop();

    defer x.release(m.gpa);
    defer a.release(m.gpa);

    const xa: ?sbl.Array = if (x.atom()) null else x.into(.array);

    if (a.atom()) {
        const ret: f64 = if (member(x, xa, a)) 1 else 0;
        return m.push(.num(ret));
    }

    const aa = a.into(.array);
    const out = sbl.Array.init(m.gpa, aa.shape(), .num) catch {
        m.throw(.oom);
        return;
    };
    for (out.items(.num), 0..) |*z, i| {
        z.* = if (member(x, xa, aa.get(i))) 1 else 0;
    }
    m.push(.array(out.freeze()));
}

fn member(x: sbl.Cell, xa: ?sbl.Array, e: sbl.Cell) bool {
    if (xa) |xs| {
        for (0..xs.sz()) |i| {
            if (same(e, xs.get(i))) return true;
        }
        return false;
    }
    return same(e, x);
}

fn same(a: sbl.Cell, x: sbl.Cell) bool {
    if (a.empty() or x.empty()) return a.empty() and x.empty();
    return match(a, x);
}

const sbl = @import("sbl");
const std = @import("std");
const match = @import("match.zig").eq;
