pub const Prim = fn (m: *sbl.Machine) void;
pub const Mod = fn (m: *sbl.Machine, f: usize) void;

pub fn run(t: Token.Kind) *const Prim {
    const arith = @import("prim/arith.zig");
    const boolean = @import("prim/bool.zig");
    const sort = @import("prim/sort.zig");
    const shape = @import("prim/shape.zig");
    const stack = @import("prim/stack.zig");
    const nyi = @import("prim/nyi.zig");
    return switch (t) {
        .id => stack.id,
        .dup => stack.dup,
        .pop => stack.drop,
        .swap => stack.swap,
        .over => stack.over,
        .rot => stack.rot,
        .iota => @import("prim/iota.zig").run,
        .length => @import("prim/length.zig").run,
        .peek => @import("prim/peek.zig").run,
        .take => @import("prim/take.zig").run,
        .drop => @import("prim/drop.zig").run,
        .shape => shape.run,
        .reshape => shape.re,
        .replicate => @import("prim/replicate.zig").run,
        .partition => @import("prim/partition.zig").run,
        .join => @import("prim/join.zig").run,
        .member => @import("prim/member.zig").run,
        .order_up => sort.up,
        .order_down => sort.down,
        .not => boolean.not,
        .add => arith.add,
        .sub => arith.sub,
        .mul => arith.mul,
        .div => arith.div,
        .pow => arith.pow,
        .mod => arith.mod,
        .min => arith.min,
        .max => arith.max,
        .eq => boolean.eq,
        .neq => boolean.neq,
        .gt => boolean.gt,
        .gt_eq => boolean.gt_eq,
        .lt => boolean.lt,
        .lt_eq => boolean.lt_eq,
        .b_and => boolean.b_and,
        .b_or => boolean.b_or,
        else => nyi.run,
    };
}

pub fn stack_effect(t: Token.Kind) ?StackEffect {
    return switch (t) {
        .id => StackEffect.init(1, 1),
        .dup => StackEffect.init(1, 2),
        .pop => StackEffect.init(1, 0),
        .swap => StackEffect.init(2, 2),
        .over => StackEffect.init(2, 3),
        .rot => StackEffect.init(3, 3),
        .iota,
        .shape,
        .length,
        .order_up,
        .order_down,
        .not,
        => StackEffect.monad,
        .peek,
        .take,
        .drop,
        .reshape,
        .replicate,
        .partition,
        .join,
        .member,
        .add,
        .sub,
        .mul,
        .div,
        .pow,
        .mod,
        .eq,
        .neq,
        .lt,
        .lt_eq,
        .gt,
        .gt_eq,
        .b_and,
        .b_or,
        .min,
        .max,
        => StackEffect.dyad,
        else => null,
    };
}

pub fn mod(t: Token.Kind) *const Mod {
    return switch (t) {
        .fold => @import("mod/fold.zig").run,
        .each => @import("mod/each.zig").run,
        .cells => @import("mod/cells.zig").run,
        .scan => @import("mod/scan.zig").run,
        else => unreachable,
    };
}

pub fn is_prim(k: Token.Kind) bool {
    const i: u8 = @backingInt(Token.Kind.id);
    const j: u8 = @backingInt(Token.Kind.max);
    const x: u8 = @backingInt(k);
    return x >= i and x <= j;
}

pub fn is_mod(k: Token.Kind) bool {
    const i: u8 = @backingInt(Token.Kind.fold);
    const j: u8 = @backingInt(Token.Kind.scan);
    const x: u8 = @backingInt(k);
    return x >= i and x <= j;
}

const std = @import("std");
const sbl = @import("sbl");
const Token = sbl.Token;
const StackEffect = sbl.bc.StackEffect;
