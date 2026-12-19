// TODO: consider desired behaviour when input is not natural
fn run(m: *sbl.Machine) void {
    const x = m.top();

    const n: isize = switch (x.k) {
        .num => @intFromFloat(@floor(x.x.num)),
        .byte => x.x.byte,
        .char, .sym => return m.throw(.type),
        .array => return run_list(m) catch m.throw(.oom),
        .none => return,
    };

    _ = m.pop();

    if (n == 0) {
        return m.push(.none());
    }

    switch (x.k) {
        inline .num, .byte => |k| {
            const arr = Array.init(m.gpa, &.{n}, .homo(k)) catch return m.throw(.oom);
            for (arr.items(.num), 0..) |*v, i| {
                v.* = @floatFromInt(i);
            }
            m.push(.array(arr.freeze()));
        },
        else => unreachable,
    }
}

fn run_list(m: *sbl.Machine) error{OutOfMemory}!void {
    const x = m.pop();

    std.debug.assert(x.is_array());
    const arr: Array = x.into(.array);
    defer arr.release(m.gpa);

    if (arr.ra() != 1) {
        return m.throw(.rank);
    }

    const ra = arr.sz();
    const ty = arr.ty();

    // TODO: avoid the scratch allocation here?
    // or consider alternative alloc strategy for temporary allocations like this one...
    const sh = try m.gpa.alloc(sbl.Array.Dim, ra);
    defer m.gpa.free(sh);

    switch (ty) {
        .num => for (arr.items(.num), 0..) |dim, i| {
            sh[i] = @intFromFloat(@floor(dim));
        },
        .byte => for (arr.items(.byte), 0..) |dim, i| {
            sh[i] = dim;
        },
        else => return m.throw(.type),
    }

    const out = try Array.init(m.gpa, sh, .any);
    errdefer out.deinit(m.gpa);

    const out_xs = out.items(.any);
    for (out_xs, 0..) |*elem, flat| {
        // TODO: consider output type with byte input
        // (.byte would match current list index generator... im not sure
        // if that is the behaviour that we actually want, with either??)
        const cur = try Array.init(m.gpa, &.{@intCast(ra)}, .num);
        const cur_xs = cur.items(.num);

        var rem = flat;
        var i = ra;
        while (i > 0) {
            i -= 1;
            const d: usize = @intCast(sh[i]);
            cur_xs[i] = @floatFromInt(rem % d);
            rem /= d;
        }

        elem.* = .array(cur.freeze());
    }

    m.push(.array(out.freeze()));
}

const Array = sbl.Array;
const std = @import("std");
const sbl = @import("sbl");
