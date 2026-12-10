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
    if (a.empty()) {
        return m.push(a);
    }

    defer a.release(m.gpa);
    if (x.empty()) {
        return m.throw(.rank);
    }

    if (x.atom()) {
        const n: sbl.Array.Dim = x.coerce(.char);
        const arr = reshape(m.gpa, a, &.{n}) catch return m.throw(.oom);
        return m.push(.array(arr));
    }

    const xs = x.into(.array);
    const ra = xs.header.rank;
    if (ra != 1) {
        return m.throw(.rank);
    }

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
    if (a.atom()) {
        return fill_atom(gpa, a, sh);
    }

    const aa = a.into(.array);
    const src_len = aa.sz();
    const kind = aa.ty();

    var mut = try sbl.Array.init(gpa, sh, kind);
    switch (kind) {
        .any => {
            var i: usize = 0;
            const dst = mut.items(.any);
            for (dst) |*elem| {
                elem.* = aa.get_own(i);
                i += 1;
                if (i == src_len) i = 0;
            }
        },
        inline else => |k| fill(k.Type(), mut.items(k), aa.items(k)),
    }

    return mut.freeze();
}

fn fill(comptime T: type, noalias dst: []T, noalias src: []const T) void {
    const n = @min(src.len, dst.len);
    @memcpy(dst[0..n], src[0..n]);
    var cnt = n;
    while (cnt < dst.len) {
        const j = @min(cnt, dst.len - cnt);
        @memcpy(dst[cnt..][0..j], dst[0..j]);
        cnt += j;
    }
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
