///(a x -- z) z = a is member of x?
pub fn run(m: *sbl.Machine) void {
    const x = m.pop();
    const a = m.pop();

    defer x.release(m.gpa);
    defer a.release(m.gpa);

    if (!a.atom()) {
        // TODO
        m.throw(.nyi);
        return;
    }

    if (x.atom()) {
        switch (a.promote(x)) {
            inline .num, .char, .byte => |k| {
                const aa = a.coerce(k);
                const xx = x.coerce(k);
                const num: f64 = @floatFromInt(@intFromBool(aa == xx));
                m.push(.num(num));
                return;
            },
            else => unreachable,
        }
    }

    const arr = x.into(.array);
    switch (arr.ty()) {
        inline .num, .char, .byte => |ak| {
            const k = comptime arr_kind(ak);
            const aa = a.coerce(k);
            const elems = arr.items(ak);
            for (elems) |elem| {
                if (elem == aa) {
                    m.push(.num(1));
                    return;
                }
            }
            m.push(.num(0));
            return;
        },
        .any => {
            m.throw(.nyi);
            return;
        },
    }
}

fn arr_kind(k: sbl.Array.Kind) sbl.Cell.Kind {
    return switch (k) {
        .num => .num,
        .char => .char,
        .byte => .byte,
        else => unreachable,
    };
}

const sbl = @import("sbl");
const std = @import("std");
