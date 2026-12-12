pub fn run(m: *sbl.Machine) void {
    run_e(m) catch |e| m.throw(.from(e));
}

// TODO: optimizations
fn run_e(m: *sbl.Machine) !void {
    const x = m.pop();
    const a = m.pop();
    defer x.release(m.gpa);
    defer a.release(m.gpa);

    if (!a.is_array()) return error.Rank;
    const aa = a.into(.array);
    if (aa.ra() == 0) return error.Rank;

    const n: usize = @intCast(aa.shape()[0]);
    const cell_shape = aa.shape()[1..];
    var cell_len: usize = 1;
    for (cell_shape) |d| cell_len *= @intCast(d);

    if (x.atom()) {
        if (aa.ra() != 1) return error.Rank;
        var i: usize = 0;
        while (i < n and !match(aa.get(i), x)) i += 1;
        m.push(.num(@floatFromInt(i)));
        return;
    }

    const xa = x.into(.array);
    if (xa.ra() + 1 < aa.ra()) return error.Rank;
    const lead = xa.ra() - (aa.ra() - 1);
    const tail_ok = std.mem.eql(Dim, xa.shape()[lead..], cell_shape);

    const out = try sbl.Array.init(m.gpa, xa.shape()[0..lead], .num);
    errdefer out.deinit(m.gpa);

    for (out.items(.num), 0..) |*dst, j| {
        var i: usize = 0;
        while (i < n) : (i += 1) {
            if (!tail_ok) continue;
            const same = for (0..cell_len) |k| {
                const p = aa.get(i * cell_len + k);
                const q = xa.get(j * cell_len + k);
                if (!match(p, q)) break false;
            } else true;
            if (same) break;
        }
        dst.* = @floatFromInt(i);
    }

    m.push(.array(out.freeze()));
}

const std = @import("std");
const sbl = @import("sbl");
const match = @import("match.zig").eq;
const Dim = sbl.Array.Dim;
