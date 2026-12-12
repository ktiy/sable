// TODO: use/report on actual source positions
kind: Kind,
msg: sbl.Cell = .none(),
i: SourceIndex = .none,

pub fn format(self: RuntimeError, w: *std.Io.Writer) !void {
    if (self.kind == .user) {
        try w.print("{f}", .{self.msg});
        return;
    }
    try w.print("!{s}", .{@tagName(self.kind)});
}

pub fn report(self: RuntimeError, w: *std.Io.Writer, buf: []const u8) !void {
    try w.print("{f}", .{self});
    _ = buf;
    try w.writeByte('\n');
    try w.flush();
}

pub const SourceIndex = enum(usize) {
    none = std.math.maxInt(usize),
    _,
};

pub const Nyi = error{Nyi};
pub const Oom = error{OutOfMemory};
pub const Bounds = error{Bounds};
pub const Domain = error{Domain};
pub const Rank = error{Rank};
pub const Shape = error{Shape};
pub const Type = error{Type};
pub const Os = error{Os};
pub const Unbound = error{Unbound};
pub const Limit = error{Limit};
pub const Any = Nyi || Oom || Bounds || Domain || Rank || Shape || Type || Os || Unbound || Limit;

pub const Kind = enum {
    none,
    nyi,
    oom,
    bounds,
    domain,
    rank,
    shape,
    type,
    os,
    unbound,
    limit,
    user,

    pub fn from(e: Any) Kind {
        return switch (e) {
            Any.Nyi => .nyi,
            Any.OutOfMemory => .oom,
            Any.Bounds => .bounds,
            Any.Domain => .domain,
            Any.Rank => .rank,
            Any.Shape => .shape,
            Any.Type => .type,
            Any.Os => .os,
            Any.Unbound => .unbound,
            Any.Limit => .limit,
        };
    }
};

pub const none = RuntimeError{ .kind = .none };

const RuntimeError = @This();
const std = @import("std");
const sbl = @import("sbl");
