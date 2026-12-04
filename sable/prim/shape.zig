const std = @import("std");
const sbl = @import("sbl");

pub fn run(m: *sbl.Machine) void {
    const xc = m.pop();
    if (xc.atom()) {
        m.push(.none());
        return;
    }

    const xs = xc.into(.array);
    const sh = xs.shape();
    const ra = xs.header.rank;
    var arr = sbl.Array.init(m.gpa, &.{ra}, .num) catch {
        xs.release(m.gpa);
        return m.throw(.oom);
    };

    for (sh[0..ra], arr.items(.num)) |dim, *dst| {
        dst.* = @floatFromInt(dim);
    }
    xs.release(m.gpa);

    m.push(.array(arr.freeze()));
}

// a x -- a reshape x
pub fn re(m: *sbl.Machine) void {
    const x = m.pop();
    const a = m.pop();

    defer x.release(m.gpa);
    if (a.empty()) return m.push(a);

    defer a.release(m.gpa);
    if (x.empty()) return m.throw(.rank);

    if (x.atom()) {
        const u = x.coerce(.char);
        var arr = sbl.Array.init(m.gpa, &.{u}, .any) catch return m.throw(.oom);

        for (arr.items(.any)[0..u], 0..) |*elem, i|
            elem.* = get_wrap(a, i);

        m.push(.array(arr.freeze()));
        return;
    }

    const xs = x.into(.array);
    const ra = xs.header.rank;
    if (ra != 1) return m.throw(.rank);

    const sh_len = xs.header.len;
    var sh_stack: [16]sbl.Array.Dim = undefined;

    const heap = sh_len > sh_stack.len;
    const sh: []sbl.Array.Dim = if (heap)
        m.gpa.alloc(sbl.Array.Dim, sh_len) catch return m.throw(.oom)
    else
        sh_stack[0..sh_len];

    defer if (heap) m.gpa.free(sh);

    var auto: ?usize = null;
    var known: usize = 1;

    for (sh, 0..) |*dim, i| {
        const elem = xs.get(i);
        if (elem.empty()) {
            if (auto) |_| return m.throw(.rank);
            auto = i;
            dim.* = 0;
        } else {
            dim.* = elem.coerce(.char);
            known *= @intCast(dim.*);
        }
    }

    if (auto) |i| {
        const total: usize = if (a.atom())
            1
        else
            a.into(.array).sz();

        if (known == 0 or total % known != 0)
            return m.throw(.rank);

        sh[i] = @intCast(total / known);
    }

    const arr = reshape(m.gpa, a, sh) catch return m.throw(.oom);
    m.push(.array(arr));
}

fn reshape(
    gpa: std.mem.Allocator,
    a: sbl.Cell,
    sh: []const sbl.Array.Dim,
) !sbl.Array {
    if (a.atom()) return fill_atom(gpa, a, sh);

    const aa = a.into(.array);
    const src_len = aa.sz();
    const k = aa.ty();

    var mut = try sbl.Array.init(gpa, sh, k);
    switch (k) {
        .num => {
            const src = aa.num_slice();
            const dst = mut.items(.num);
            for (dst, 0..) |*elem, i| {
                elem.* = src[i % src_len];
            }
        },
        .byte => {
            const src = aa.byte_slice();
            const dst = mut.items(.byte);
            for (dst, 0..) |*elem, i| {
                elem.* = src[i % src_len];
            }
        },
        .char => {
            const src = aa.char_slice();
            const dst = mut.items(.char);
            for (dst, 0..) |*elem, i| {
                elem.* = src[i % src_len];
            }
        },
        .any => {
            const dst = mut.items(.any);
            for (dst, 0..) |*elem, i| {
                elem.* = aa.get_own(i % src_len);
            }
        },
    }

    return mut.freeze();
}

fn fill_atom(
    gpa: std.mem.Allocator,
    atom: sbl.Cell,
    sh: []const sbl.Array.Dim,
) !sbl.Array {
    switch (atom.k) {
        .num => {
            var mut = try sbl.Array.init(gpa, sh, .num);
            @memset(mut.items(.num), atom.into(.num));
            return mut.freeze();
        },
        .byte => {
            var mut = try sbl.Array.init(gpa, sh, .byte);
            @memset(mut.items(.num), atom.into(.byte));
            return mut.freeze();
        },
        .char => {
            var mut = try sbl.Array.init(gpa, sh, .num);
            @memset(mut.items(.num), atom.into(.byte));
            return mut.freeze();
        },
        else => {
            var mut = try sbl.Array.init(gpa, sh, .any);
            for (mut.items(.any)) |*elem| {
                elem.* = atom.dupe();
            }
            return mut.freeze();
        },
    }
}

fn get_wrap(x: sbl.Cell, i: usize) sbl.Cell {
    if (x.atom()) return x;

    const arr = x.into(.array);
    const idx = i % arr.header.len;

    const y = arr.get(idx);
    return y.dupe();
}
