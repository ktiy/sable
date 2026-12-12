pub fn run(m: *sbl.Machine) void {
    run_e(m) catch |e| m.throw(.from(e));
}

fn run_e(m: *sbl.Machine) !void {
    const x = m.pop();
    errdefer x.release(m.gpa);

    if (x.atom()) return sbl.Err.Type;
    const arr = x.into(.array);

    if (arr.ty() != .char) return sbl.Err.Type;
    m.msg_throw(x);
}

const std = @import("std");
const sbl = @import("sbl");
