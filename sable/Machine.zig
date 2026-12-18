gpa: std.mem.Allocator,
io: std.Io,
prog: sbl.bc.Program,
dat: [dat_stack_size]Cell = @splat(.none()),
ret: [ret_stack_size]usize = @splat(0),
ip: usize = 0,
dat_p: usize = 0,
ret_p: usize = 0,
e: sbl.RuntimeError = .none,
mem: std.ArrayList(?Cell) = .empty,
args: sbl.Cell = .none(),
stdout: ?*std.Io.Writer = null,
calls_remaining: u64 = std.math.maxInt(u64),
st: *sbl.SymTable = undefined,

pub fn init(
    gpa: std.mem.Allocator,
    io: std.Io,
    p: sbl.bc.Program,
    st: *sbl.SymTable,
) Machine {
    return .{
        .gpa = gpa,
        .io = io,
        .prog = p,
        .st = st,
    };
}

pub fn deinit(m: *Machine) void {
    m.unwind();
    m.args.release(m.gpa);
    for (m.mem.items) |slot| {
        if (slot) |s| s.release(m.gpa);
    }
    m.mem.deinit(m.gpa);
}

pub fn run(m: *Machine) bool {
    return m.call(m.ip);
}

pub fn call(m: *Machine, f: usize) bool {
    if (m.ret_p >= ret_stack_size) {
        m.throw(.oom);
        return false;
    }

    if (m.calls_remaining == 0) {
        m.throw(.limit);
        return false;
    }
    m.calls_remaining -= 1;

    const base = m.ret_p;
    m.ret[base] = m.ip;
    m.ret_p += 1;
    m.ip = f;

    if (m.exec(base)) return true;

    m.ret_p = base;
    return false;
}

pub fn exec(m: *Machine, base: usize) bool {
    const bc = m.prog.bc;
    const lambdas = m.prog.lambdas;
    var ip = m.ip;

    loop: switch (bc[ip]) {
        .dup => {
            @branchHint(.likely);
            std.debug.assert(m.dat_p >= 1);
            m.push(m.dat[m.dat_p - 1].dupe());
            ip += 1;
            continue :loop bc[ip];
        },
        .pop => {
            @branchHint(.likely);
            m.pop().release(m.gpa);
            ip += 1;
            continue :loop bc[ip];
        },
        .swap => {
            @branchHint(.likely);
            const p = m.dat_p;
            std.debug.assert(p >= 2);
            const i, const j = .{ p - 1, p - 2 };
            const dat_i = m.dat[i];
            m.dat[i] = m.dat[j];
            m.dat[j] = dat_i;
            ip += 1;
            continue :loop bc[ip];
        },
        .over => {
            @branchHint(.likely);
            std.debug.assert(m.dat_p >= 2);
            m.push(m.dat[m.dat_p - 2].dupe());
            ip += 1;
            continue :loop bc[ip];
        },
        .rot => {
            @branchHint(.likely);
            const p = m.dat_p;
            std.debug.assert(p >= 3);
            const i, const j, const k = .{ p - 1, p - 2, p - 3 };
            const x = m.dat[k];
            m.dat[k] = m.dat[j];
            m.dat[j] = m.dat[i];
            m.dat[i] = x;
            ip += 1;
            continue :loop bc[ip];
        },
        .call_builtin => |id| {
            m.ip = ip + 1;
            sbl.builtins.run(m, id);
            if (m.e.kind != .none) return false;
            ip += 1;
            continue :loop bc[ip];
        },
        .call_val => |cell| {
            m.push(cell.dupe());
            ip += 1;
            continue :loop bc[ip];
        },
        .call_arr => |idx| {
            m.push(.array(m.prog.arrays[idx].ref()));
            ip += 1;
            continue :loop bc[ip];
        },
        .call_sym => |i| {
            const maybe = if (i < m.mem.items.len) m.mem.items[i] else null;
            const x = maybe orelse {
                m.throw(.unbound);
                return m.fail_at(ip);
            };

            m.push(x.dupe());
            ip += 1;
            continue :loop bc[ip];
        },
        .call_prim => |prim| {
            m.ip = ip + 1;
            sbl.primitives.run(prim)(m);
            if (m.e.kind != .none) return false;
            ip += 1;
            continue :loop bc[ip];
        },
        .call_prim_mod => |x| {
            m.ip = ip + 1;
            const mod = sbl.primitives.mod_prim(x.mod);
            mod(m, x.prim);
            if (m.e.kind != .none) return false;
            ip += 1;
            continue :loop bc[ip];
        },
        .call_lam => |idx| {
            if (m.ret_p >= ret_stack_size) {
                m.throw(.oom);
                return m.fail_at(ip);
            }

            m.ret[m.ret_p] = ip + 1;
            m.ret_p += 1;
            ip = lambdas[idx];
            continue :loop bc[ip];
        },
        .call_lam_mod => |x| {
            m.ip = ip + 1;
            const mod = sbl.primitives.mod(x.mod);
            mod(m, lambdas[x.lam]);
            if (m.e.kind != .none) return false;
            ip += 1;
            continue :loop bc[ip];
        },
        .copy => |n| {
            const p = m.dat_p;
            std.debug.assert(p >= n);
            if (p + n > dat_stack_size) {
                m.throw(.oom);
                return m.fail_at(ip);
            }
            for (0..n) |i| {
                const c = m.dat[p - n + i];
                m.push(c.dupe());
            }
            ip += 1;
            continue :loop bc[ip];
        },
        .jump => |off| {
            ip += @as(usize, off) + 1;
            continue :loop bc[ip];
        },
        .jump_ifz => |off| {
            const c = m.pop();
            const zero = switch (c.k) {
                inline .num, .byte, .char => |k| c.into(k) == 0,
                .none => true,
                .sym, .array => {
                    c.release(m.gpa);
                    m.throw(.type);
                    return m.fail_at(ip);
                },
            };
            if (zero) ip += @as(usize, off);
            ip += 1;
            continue :loop bc[ip];
        },
        .pop_into_sym => |i| {
            const val = m.pop();
            const slot = m.slot_ptr(i) catch {
                val.release(m.gpa);
                m.throw(.oom);
                return false;
            };
            if (slot.*) |old| old.release(m.gpa);
            slot.* = val;
            ip += 1;
            continue :loop bc[ip];
        },
        .pop_into_arr => |num| {
            const arr = sbl.Array.init(m.gpa, &.{@intCast(num)}, .any) catch {
                m.throw(.oom);
                return m.fail_at(ip);
            };
            const slice = arr.items(.any);
            for (0..num) |j| {
                const i = num - 1 - j;
                slice[i] = m.pop();
            }

            const ret = arr.downcast(m.gpa) catch {
                arr.deinit(m.gpa);
                m.throw(.oom);
                return m.fail_at(ip);
            };

            m.push(.array(ret.freeze()));
            ip += 1;
            continue :loop bc[ip];
        },
        .sym_lit => |sym| {
            m.push(.sym(@fromBackingInt(sym)));
            ip += 1;
            continue :loop bc[ip];
        },
        .clear_syms => |c| {
            const i, const j = .{ c.i, c.j };
            const end = @min(j, m.mem.items.len);

            for (m.mem.items[i..end]) |*slot| {
                if (slot.*) |x| x.release(m.gpa);
                slot.* = null;
            }
            ip += 1;
            continue :loop bc[ip];
        },
        .ret => {
            m.ret_p -= 1;
            ip = m.ret[m.ret_p];
            if (m.ret_p == base) {
                m.ip = ip;
                return true;
            }
            continue :loop bc[ip];
        },
    }
    return true;
}

inline fn fail_at(m: *Machine, ip: usize) bool {
    m.ip = ip + 1;
    return false;
}

pub fn unwind(m: *Machine) void {
    while (m.dat_p > 0) m.pop().release(m.gpa);
    m.ret_p = 0;
}

pub fn get_slot(m: *Machine, i: u32) ?Cell {
    const maybe = if (i < m.mem.items.len) m.mem.items[i] else null;
    if (maybe) |x| {
        x.dupe();
        m.push(x);
    }
    m.throw(.unbound);
    return null;
}

pub fn slot_ptr(m: *Machine, i: u32) !*?Cell {
    const len = m.mem.items.len;
    if (i >= len) {
        try m.mem.appendNTimes(m.gpa, null, i + 1 - len);
    }
    return &m.mem.items[i];
}

pub fn print(m: *Machine, comptime fmt: []const u8, args: anytype) void {
    if (m.stdout) |w| {
        w.print(fmt, args) catch return m.throw(.oom);
        return;
    }

    switch (builtin.os.tag) {
        .freestanding => {},
        else => std.debug.print(fmt, args),
    }
}

pub fn set_args(m: *Machine, av: []const []const u8) !void {
    m.args.release(m.gpa);

    const args = try sbl.Array.init(m.gpa, &.{@intCast(av.len)}, .any);
    for (args.items(.any), av) |*res, arg| {
        const view = try std.unicode.Utf8View.init(arg);
        var iter = view.iterator();

        var chars: std.ArrayList(u32) = .empty;
        defer chars.deinit(m.gpa);

        while (iter.nextCodepoint()) |cp| {
            try chars.append(m.gpa, cp);
        }

        const len: i64 = @intCast(chars.items.len);
        const ret = try sbl.Array.init(m.gpa, &.{len}, .char);
        @memcpy(ret.items(.char), chars.items);

        res.* = .array(ret.freeze());
    }

    m.args = .array(args.freeze());
}

pub fn throw(m: *Machine, e: sbl.RuntimeError.Kind) void {
    m.e = .{ .kind = e, .msg = undefined };
}

pub fn msg_throw(m: *Machine, msg: Cell) void {
    m.e = .{ .kind = .user, .msg = msg };
}

pub fn push(m: *Machine, x: Cell) void {
    std.debug.assert(m.dat_p < dat_stack_size);
    m.dat[m.dat_p] = x;
    m.dat_p += 1;
}

pub fn top(m: *Machine) *Cell {
    std.debug.assert(m.dat_p > 0);
    return &m.dat[m.dat_p - 1];
}

pub fn pop(m: *Machine) Cell {
    std.debug.assert(m.dat_p > 0);
    m.dat_p -= 1;
    return m.dat[m.dat_p];
}

pub inline fn invoke(m: *sbl.Machine, f: anytype) bool {
    if (comptime @TypeOf(f) == usize) return m.call(f);
    f(m);
    return m.e.kind == .none;
}

const Machine = @This();

const dat_stack_size = 256;
const ret_stack_size = 256;

const builtin = @import("builtin");
const std = @import("std");
const sbl = @import("sbl");
const Cell = sbl.Cell;
const Symbol = sbl.SymTable.Symbol;
