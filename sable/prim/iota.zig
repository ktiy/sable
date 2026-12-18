const std = @import("std");
const sbl = @import("sbl");

pub fn run(m: *sbl.Machine) void {
    const x = m.top();

    const n: isize = switch (x.k) {
        .num => @intFromFloat(x.x.num),
        .byte => x.x.byte,
        .char, .sym => return m.throw(.type),
        // TODO: rank > 0
        .array => return m.throw(.nyi),
        .none => return,
    };

    _ = m.pop();

    if (n == 0) {
        return m.push(.none());
    }

    switch (x.k) {
        inline .num, .byte => |k| {
            const arr = array(m, n, .homo(k)) orelse return;
            for (arr.items(.num), 0..) |*v, i| {
                v.* = @floatFromInt(i);
            }
            m.push(.array(arr.freeze()));
        },
        else => unreachable,
    }
}

fn array(m: *sbl.Machine, len: isize, comptime ty: sbl.Array.Kind) ?sbl.Array.Mutable {
    return sbl.Array.init(m.gpa, &[_]sbl.Array.Dim{len}, ty) catch {
        m.throw(.oom);
        return null;
    };
}
