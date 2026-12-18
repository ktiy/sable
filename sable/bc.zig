pub const Program = struct {
    bc: []const Inst = undefined,
    loc: []const Span = undefined,
    arrays: []const Array = undefined,
    lambdas: []const usize = undefined,
    errors: []const CompileError,

    pub const empty: Program = .{
        .bc = &.{},
        .loc = &.{},
        .arrays = &.{},
        .lambdas = &.{},
        .errors = &.{},
    };

    pub fn deinit(self: *Program, gpa: std.mem.Allocator) void {
        if (self.errors.len > 0) {
            gpa.free(self.errors);
            return;
        }
        for (self.arrays) |a| a.release(gpa);
        gpa.free(self.bc);
        gpa.free(self.loc);
        gpa.free(self.arrays);
        gpa.free(self.lambdas);
        gpa.free(self.errors);
    }
};

pub const Inst = union(enum) {
    dup,
    pop,
    swap,
    over,
    rot,
    call_builtin: sbl.builtins.Builtin,
    call_val: Cell,
    call_arr: usize,
    call_sym: u32,
    call_prim: sbl.primitives.Prim,
    call_prim_mod: struct { prim: sbl.primitives.Prim, mod: sbl.primitives.Mod },
    call_lam: usize,
    call_lam_mod: struct { lam: u32, mod: sbl.primitives.Mod },
    copy: u32,
    jump: u32,
    jump_ifz: u32,
    pop_into_sym: u32,
    pop_into_arr: u32,
    clear_syms: struct { i: u32, j: u32 },
    sym_lit: u32,
    ret,

    pub fn format(self: Inst, w: *std.Io.Writer) !void {
        switch (self) {
            .dup, .pop, .swap, .over, .rot => try w.print("{s}", .{@tagName(self)}),
            .call_builtin => |x| try w.print("CALL @{s}", .{@tagName(x)}),
            .call_val => |x| try w.print("PUSH {f}", .{x}),
            .call_arr => |x| try w.print("PUSH (array #{x})", .{x}),
            .call_sym => |x| try w.print("CALL (symbol #{x})", .{x}),
            .call_prim => |x| try w.print("CALL {}", .{x}),
            .call_prim_mod => |x| try w.print("CALL {} ({})", .{ x.mod, x.prim }),
            .call_lam => |x| try w.print("CALL (func #{x})", .{x}),
            .call_lam_mod => |x| try w.print("CALL {} (func #{x})", .{ x.mod, x.lam }),
            .copy => |x| try w.print("COPY {d}", .{x}),
            .jump => |x| try w.print("JMP +{d}", .{x}),
            .jump_ifz => |x| try w.print("JMP IF ZERO +{d}", .{x}),
            .pop_into_sym => |x| try w.print("-> (sym #{x})", .{x}),
            .pop_into_arr => |x| try w.print("[{d} ->]", .{x}),
            .sym_lit => |x| try w.print("PUSH (symbol #{x})", .{x}),
            .clear_syms => |x| try w.print("CLEAR (#{x}..#{x})", .{ x.i, x.j }),
            .ret => try w.print("RETURN", .{}),
        }
    }
};

pub const StackEffect = struct {
    in: usize,
    out: usize,
    diverge: bool = false,

    pub fn init(in: usize, out: usize) StackEffect {
        return .{ .in = in, .out = out };
    }

    pub fn exit(x: StackEffect) StackEffect {
        var ret = x;
        ret.diverge = true;
        return ret;
    }

    pub fn eq(a: StackEffect, b: StackEffect) bool {
        return a.diverge and b.diverge or (a.in == b.in and a.out == b.out);
    }

    pub const nilad: StackEffect = .init(0, 1);
    pub const monad: StackEffect = .init(1, 1);
    pub const dyad: StackEffect = .init(2, 1);

    pub fn delta(self: StackEffect) isize {
        const in: isize = @intCast(self.in);
        const out: isize = @intCast(self.out);
        return out - in;
    }

    pub fn then(x: StackEffect, y: StackEffect) StackEffect {
        const xh = @min(x.out, y.in);
        const yn = y.in - xh;
        return .{
            .in = x.in + yn,
            .out = x.out - xh + y.out,
            .diverge = x.diverge or y.diverge,
        };
    }
};

const std = @import("std");
const sbl = @import("sbl");
const Array = sbl.Array;
const Cell = sbl.Cell;
const CompileError = sbl.CompileError;
const Token = sbl.Token;
const Span = sbl.SourceFile.Span;
const Symbol = sbl.SymTable.Symbol;
