pub const PrimFn = fn (m: *sbl.Machine) void;
pub const ModFn = fn (m: *sbl.Machine, f: usize) void;
pub const ModPrimFn = fn (m: *sbl.Machine, p: Prim) void;

pub const Prim = enum(u8) {
    //monad
    throw = 0,
    iota,
    shape,
    length,
    order_up,
    order_down,
    floor,
    ceil,
    not,

    //dyad
    peek,
    index_of,
    drop,
    take,
    reshape,
    replicate,
    partition,
    join,
    member,

    //dyad logic
    match,
    eq,
    neq,
    gt,
    gt_eq,
    lt,
    lt_eq,
    b_and,
    b_or,

    //dyad arith
    add,
    sub,
    mul,
    div,
    pow,
    mod,
    min,
    max,

    pub fn from(k: Token.Kind) Prim {
        const i: u8 = @backingInt(k);
        return @fromBackingInt(@intCast(i));
    }
};

pub const Mod = enum(u8) {
    fold,
    each,
    cells,
    scan,

    _internal,
    each2,

    pub fn from(k: Token.Kind) Mod {
        const i: u8 = @backingInt(k);
        return @fromBackingInt(@intCast(i - glyphs.uprims.len));
    }
};

comptime {
    std.debug.assert(glyphs.uprims.len == @typeInfo(Prim).@"enum".field_names.len);
    std.debug.assert(glyphs.umods.len == @backingInt(Mod._internal));
}

pub fn run(t: Prim) *const PrimFn {
    const arith = @import("prim/arith.zig");
    const boolean = @import("prim/bool.zig");
    const sort = @import("prim/sort.zig");
    const shape = @import("prim/shape.zig");
    return switch (t) {
        .throw => @import("prim/throw.zig").run,
        .iota => @import("prim/iota.zig").run,
        .length => @import("prim/length.zig").run,
        .peek => @import("prim/peek.zig").run,
        .index_of => @import("prim/index_of.zig").run,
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
        .floor => arith.floor,
        .ceil => arith.ceil,
        .not => boolean.not,
        .add => arith.add,
        .sub => arith.sub,
        .mul => arith.mul,
        .div => arith.div,
        .pow => arith.pow,
        .mod => arith.mod,
        .min => arith.min,
        .max => arith.max,
        .match => @import("prim/match.zig").run,
        .eq => boolean.eq,
        .neq => boolean.neq,
        .gt => boolean.gt,
        .gt_eq => boolean.gt_eq,
        .lt => boolean.lt,
        .lt_eq => boolean.lt_eq,
        .b_and => boolean.b_and,
        .b_or => boolean.b_or,
    };
}

pub fn stack_effect(t: Prim) StackEffect {
    return switch (t) {
        .throw => .exit(.monad),
        .iota,
        .shape,
        .length,
        .order_up,
        .order_down,
        .floor,
        .ceil,
        .not,
        => StackEffect.monad,
        .peek,
        .index_of,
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
        .match,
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
    };
}

pub fn mod(t: Mod) *const ModFn {
    return switch (t) {
        .fold => @import("mod/fold.zig").run,
        .each => @import("mod/each.zig").run,
        .cells => @import("mod/cells.zig").run,
        .scan => @import("mod/scan.zig").run,

        ._internal => unreachable,
        .each2 => @import("mod/each.zig").run2,
    };
}

pub fn mod_prim(t: Mod) *const ModPrimFn {
    return switch (t) {
        .fold => @import("mod/fold.zig").run_p,
        .each => @import("mod/each.zig").run_p,
        .cells => @import("mod/cells.zig").run_p,
        .scan => @import("mod/scan.zig").run_p,

        ._internal => unreachable,
        .each2 => @import("mod/each.zig").run2_p,
    };
}

const std = @import("std");
const sbl = @import("sbl");
const glyphs = @import("glyphs.zig");
const Token = sbl.Token;
const StackEffect = sbl.bc.StackEffect;
