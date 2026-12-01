export fn alloc(len: usize) ?[*]u8 {
    const buf = gpa.alloc(u8, len) catch return null;
    return buf.ptr;
}

export fn free(ptr: [*]u8, len: usize) void {
    gpa.free(ptr[0..len]);
}

export fn sbl_result_ptr() [*]const u8 {
    return result.ptr;
}

export fn sbl_result_len() usize {
    return result.len;
}

export fn sbl_highlight(ptr: [*]const u8, len: usize) bool {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();

    var aw: std.Io.Writer.Allocating = .init(gpa);
    defer aw.deinit();

    if (result.len > 0) gpa.free(result);
    result = &.{};

    highlight(arena.allocator(), ptr[0..len], &aw.writer) catch return false;
    result = gpa.dupe(u8, aw.written()) catch return false;
    return true;
}

export fn sbl_eval(ptr: [*]const u8, len: usize, max_steps: u32) bool {
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();

    const ally = arena.allocator();
    var aw: std.Io.Writer.Allocating = .init(gpa);

    if (result.len > 0) gpa.free(result);
    const ok = run(ally, ptr[0..len], max_steps, &aw.writer) catch |e| {
        aw.writer.print("err: {s}\n", .{@errorName(e)}) catch {};
        result = gpa.dupe(u8, aw.written()) catch &.{};
        return false;
    };

    result = gpa.dupe(u8, aw.written()) catch &.{};
    return ok;
}

fn run(ally: std.mem.Allocator, text: []const u8, max_steps: u32, w: *std.Io.Writer) !bool {
    const content = try ally.dupeSentinel(u8, text, 0);
    defer ally.free(content);

    const src: sbl.SourceFile = .{ .path = "<repl>", .content = content };

    var lex: sbl.Token.Lexer = .init(src.content, 0);
    var tokens = lex.collect(ally) catch |e| {
        const loc: sbl.SourceFile.Position = .cursor(src.content, lex.pos);
        try w.print("{d}:{d}: {s}\n", .{ loc.line, loc.column, @errorName(e) });
        return false;
    };
    defer tokens.deinit(ally);

    var ast: sbl.Syntax = try .parse(ally, tokens);
    defer ast.deinit(ally);
    if (try report(w, src, ast.errors)) return false;

    var st: sbl.SymTable = try .init(ally);
    defer st.deinit();

    const sema = try sbl.Analysis.run(ally, ast, tokens, src.content, &st);
    defer sema.deinit(ally);
    if (try report(w, src, sema.errors)) return false;

    var env: sbl.Compiler.Env = .empty;
    defer env.deinit(ally);

    var prog = try sbl.Compiler.run(ally, ast, tokens, src.content, &st, sema, &env, 0, 0);
    defer prog.deinit(ally);
    if (try report(w, src, prog.errors)) return false;

    var m = sbl.Machine.init(ally, io, prog);
    defer m.deinit();
    m.stdout = w;
    var cnt: u64 = 0;
    while (m.step()) : (cnt += 1) {
        if (cnt >= max_steps) {
            try w.print("sorry\n", .{});
            return false;
        }
    }

    if (m.e.kind != .none) {
        try m.e.report(w, src.content);
        return false;
    }

    const n: usize = @intCast(m.dat_p);
    if (n > 0) {
        for (m.dat[0..n]) |c| try w.print("{f}\n", .{c});
    }
    return true;
}

fn report(w: *std.Io.Writer, src: sbl.SourceFile, es: []const sbl.CompileError) !bool {
    for (es) |e| try e.report(w, src);
    return es.len > 0;
}

fn highlight(ally: std.mem.Allocator, text: []const u8, w: *std.Io.Writer) !void {
    const buf = try ally.dupeSentinel(u8, text, 0);

    var lex: sbl.Token.Lexer = .{ .buf = buf, .pos = 0 };
    var done: usize = 0;

    while (true) {
        const t = lex.next() catch {
            const at: usize = lex.pos;
            var end = at;
            if (end < buf.len)
                end += std.unicode.utf8ByteSequenceLength(buf[end]) catch 1;
            end = @min(end, buf.len);

            try emit(w, "err", buf[done..end]);
            done = end;
            lex.buf = buf;
            lex.pos = @intCast(end);
            continue;
        };
        if (t.kind == .eof) break;

        var i: usize = t.pos.start;
        const j: usize = t.pos.end;

        if (t.kind == .builtin) {
            if (i >= 1 and buf[i - 1] == '@') i -= 1;
            if (i >= 3 and std.mem.eql(u8, buf[i - 3 .. i], "⎕")) i -= 3;
        }

        try emit(w, null, buf[done..i]);
        try emit(w, class(t.kind), buf[i..j]);
        done = j;
    }

    const rest = buf[done..];
    var i: usize = 0;
    while (i < rest.len and std.mem.findScalar(u8, " \t\r\n", rest[i]) != null) {
        i += 1;
    }
    try emit(w, null, rest[0..i]);
    try emit(w, if (i < rest.len and rest[i] == '%') "comment" else null, rest[i..]);
}

fn class(k: sbl.Token.Kind) ?[]const u8 {
    return switch (k) {
        .comment_line => "comment",
        .string, .string_line => "string",
        .builtin => "builtin",
        .char => "char",
        .real,
        .byte,
        .none,
        => "num",

        .lambda,
        .array_open,
        .array_close,
        .brace_open,
        .brace_close,
        .paren_open,
        .paren_close,
        .left_arrow,
        .guard,
        .semicolon,
        .strand,
        => "syntax",

        .id,
        .dup,
        .pop,
        .swap,
        .over,
        .rot,
        => "stack",

        .iota,
        .shape,
        .length,
        .order_up,
        .order_down,
        .not,
        => "monad",

        .peek,
        .take,
        .drop,
        .reshape,
        .replicate,
        .partition,
        .join,
        .member,
        .eq,
        .neq,
        .lt,
        .lt_eq,
        .gt,
        .gt_eq,
        .b_and,
        .b_or,
        .add,
        .sub,
        .mul,
        .div,
        .pow,
        .mod,
        .min,
        .max,
        => "dyad",

        .fold,
        .each,
        .cells,
        .scan,
        => "mod",

        .symbol, .newline, .eof, .unknown => null,
    };
}

fn emit(w: *std.Io.Writer, ty: ?[]const u8, str: []const u8) !void {
    if (str.len == 0) return;
    if (ty) |c| try w.print("<span class=\"sbl_{s}\">", .{c});
    for (str) |b| switch (b) {
        '&' => try w.writeAll("&amp;"),
        '<' => try w.writeAll("&lt;"),
        '>' => try w.writeAll("&gt;"),
        else => try w.writeByte(b),
    };
    if (ty != null) try w.writeAll("</span>");
}

pub const std_options: std.Options = .{ .logFn = no_log };

fn no_log(
    comptime _: std.log.Level,
    comptime _: @TypeOf(.a),
    comptime _: []const u8,
    _: anytype,
) void {}

var result: []u8 = &.{};

const gpa = std.heap.wasm_allocator;
const io: std.Io = .failing;

const std = @import("std");
const sbl = @import("sbl");
