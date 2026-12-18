// zig fmt: off
pub const prims = "!⍳⍴‖△▽⌊⌈¬□⍸↓↑ϼ/⊂⍪∊≡=≠>≥<≤∧∨+-×÷*|↧↥";
pub const pkeys = "‿islrRfF‿pIdtS/ejEx‿=‿>‿<&|‿‿+-‿‿mM";
pub const mods  = "ˊ¨⍤ˋ";
pub const mkeys = "1234";
pub const glyphs= "∘.,⊣⫣⫤" ++ prims ++ mods  ++ "‿⋄←¯∅@⎕%";
pub const keys  = "c‿‿9(8" ++ pkeys ++ mkeys ++ " ;[_n‿@‿";

pub const uprims = utf32(prims);
pub const upkeys = utf32(pkeys);
pub const umods  = utf32(mods);
pub const umkeys = utf32(mkeys);
pub const uglyphs= utf32(glyphs);
pub const ukeys  = utf32(keys);
// zig fmt: on

fn utf32(comptime in: []const u8) []const u32 {
    comptime {
        const len = std.unicode.utf8CountCodepoints(in) catch @panic("utf32");
        var buf: [len]u32 = undefined;
        var view = std.unicode.Utf8View.initComptime(in);
        var it = view.iterator();
        var i: usize = 0;
        while (it.nextCodepoint()) |cp| : (i += 1) {
            buf[i] = cp;
        }
        const str = buf;
        return &str;
    }
}

const std = @import("std");
