pub fn run(m: *sbl.Machine) void {
    const ok = run_e(m);
    m.push(.num(if (ok) 1 else 0));
}

fn run_e(m: *sbl.Machine) bool {
    const x = m.pop();
    const a = m.pop();

    const a_atom = a.atom();
    const x_atom = x.atom();

    if (a_atom and x_atom) {
        return x.compare(a) == .eq;
    }

    if (a_atom or x_atom) return false;

    const aa = a.into(.array);
    const xa = x.into(.array);
    defer aa.release(m.gpa);
    defer xa.release(m.gpa);

    if (aa.ra() != xa.ra()) return false;

    const len = aa.sz();
    if (len != xa.sz()) return false;

    for (aa.shape(), xa.shape()) |ad, xd| {
        if (ad != xd) return false;
    }

    const ty = aa.ty();
    const x_ty = xa.ty();
    if (ty == .any or x_ty == .any) {
        for (0..len) |i| {
            const a_elem = aa.get(i);
            const x_elem = xa.get(i);
            if (a_elem.compare(x_elem) != .eq) return false;
        }
        return true;
    }

    if (ty != x_ty) return false;

    switch (ty) {
        inline .num, .char, .byte => |k| {
            const as = aa.items(k);
            const xs = xa.items(k);
            for (as, xs) |ax, xx| {
                if (ax != xx) return false;
            }
            return true;
        },
        else => unreachable,
    }
}

const std = @import("std");
const sbl = @import("sbl");
