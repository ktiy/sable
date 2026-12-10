fn eval(
    gpa: std.mem.Allocator,
    src: [:0]const u8,
    out: *std.Io.Writer,
) !sbl.RuntimeError.Kind {
    var lex: sbl.Token.Lexer = .init(src, 0);
    var ts = try lex.collect(gpa);
    defer ts.deinit(gpa);

    var ast: sbl.Syntax = try .parse(gpa, ts);
    defer ast.deinit(gpa);
    if (ast.errors.len > 0) return error.Parse;

    var st: sbl.SymTable = try .init(gpa);
    defer st.deinit();

    const sema = try sbl.Analysis.run(gpa, ast, ts, src, &st);
    defer sema.deinit(gpa);
    if (ast.errors.len > 0) return error.Analysis;

    var env: sbl.Compiler.Env = .empty;
    defer env.deinit(gpa);

    var prog = try sbl.Compiler.run(gpa, ast, ts, src, &st, sema, &env, 0, 0);
    defer prog.deinit(gpa);
    if (prog.errors.len > 0) return error.Compile;

    var m = sbl.Machine.init(gpa, .failing, prog);
    defer m.deinit();

    m.stdout = out;
    _ = m.run();

    switch (m.e.kind) {
        .none => {},
        .oom => return error.OutOfMemory,
        else => |k| return k,
    }

    for (m.dat[0..m.dat_p]) |x| try out.print("{f}\n", .{x});
    return .none;
}

fn expect_out(src: [:0]const u8, want: []const u8) !void {
    var buf: [1024]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);

    const kind = try eval(std.testing.allocator, src, &w);
    try std.testing.expectEqual(.none, kind);
    try std.testing.expectEqualStrings(want, w.buffered());
}

test "nested arrays released" {
    try expect_out("[1‿2;3‿4]", "[[1 2] [3 4]]\n");
    try expect_out("[\"ab\";\"cd\"]", "[\"ab\" \"cd\"]\n");
    try expect_out("1‿2‿3 ι¨", "[[0] [0 1] [0 1 2]]\n");
}

test "scan over arrays" {
    try expect_out("(1‿2)‿(3‿4) ⌢ˋ", "[[1 2] [1 2 3 4]]\n");
}

const std = @import("std");
const sbl = @import("sbl");
