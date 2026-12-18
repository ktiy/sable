pub fn build(b: *std.Build) void {
    const optimize = b.standardOptimizeOption(.{});
    const target = b.standardTargetOptions(.{});

    const wasm_target = b.resolveTargetQuery(.{
        .cpu_arch = .wasm64,
        .os_tag = .freestanding,
    });

    const options = opts: {
        const o = b.addOptions();
        o.addOption([]const u8, "version", manifest.version);
        break :opts o;
    };

    const known_folders = ret: {
        const dep = b.dependency("known_folders", .{
            .target = target,
            .optimize = optimize,
        });
        const mod = dep.module("known-folders");
        break :ret mod;
    };

    const imports = [_]std.Build.Module.Import{
        .{ .name = "known_folders", .module = known_folders },
    };

    const sable = build_exe(
        b,
        "sbl",
        "sable/main.zig",
        target,
        optimize,
        options,
        &imports,
    );

    const sbl_wasm = b.createModule(.{
        .root_source_file = b.path("sable/main.zig"),
        .target = wasm_target,
        .optimize = .ReleaseSmall,
    });
    sbl_wasm.addImport("build_options", options.createModule());
    sbl_wasm.addImport("sbl", sbl_wasm);

    const wasm = b.addExecutable(.{
        .name = "sbl",
        .root_module = b.createModule(.{
            .root_source_file = b.path("sable/wasm.zig"),
            .target = wasm_target,
            .optimize = .ReleaseSmall,
            .imports = &.{.{ .name = "sbl", .module = sbl_wasm }},
        }),
    });
    wasm.entry = .disabled;
    wasm.rdynamic = true;

    const sable_mod_tests = b.addTest(.{ .root_module = sable });

    const run_sable_mod_tests = b.addRunArtifact(sable_mod_tests);

    const web_step = b.step("web", "Build wasm");
    const install_wasm = b.addInstallFileWithDir(
        wasm.getEmittedBin(),
        .prefix,
        "web/dat/sbl.wasm",
    );

    const install_web_files = b.addInstallDirectory(.{
        .source_dir = b.path("web"),
        .install_dir = .prefix,
        .install_subdir = "web",
    });

    const web_pad_header = b.fmt(
        \\let glyphs = Array.from("{s}");
        \\let glyph_keys = Array.from("{s}");
        \\
        \\
    , .{ glyphs.glyphs, glyphs.keys });

    const web_pad_body = @embedFile("web/src/pad.js");

    const wf = b.addWriteFiles();
    const web_pad = wf.add("pad.js", b.fmt("{s}{s}", .{
        web_pad_header,
        web_pad_body,
    }));

    const install_web_pad = b.addInstallFile(web_pad, "web/src/pad.js");

    install_web_pad.step.dependOn(&install_web_files.step);

    web_step.dependOn(&install_wasm.step);
    web_step.dependOn(&install_web_pad.step);

    const test_step = b.step("test", "Run tests");
    test_step.dependOn(&run_sable_mod_tests.step);
}

fn build_exe(
    b: *std.Build,
    comptime name: []const u8,
    src: []const u8,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    options: *std.Build.Step.Options,
    imports: []const std.Build.Module.Import,
) *std.Build.Module {
    const small = optimize == .small;

    const module = b.addModule(name, .{
        .root_source_file = b.path(src),
        .target = target,
        .optimize = optimize,
        .single_threaded = true,
        .imports = imports,
        .strip = small,
        .unwind_tables = if (small) .none else null,
        .omit_frame_pointer = small,
    });

    module.addImport(name, module);
    module.addOptions("build_options", options);

    const exe = b.addExecutable(.{
        .name = name,
        .root_module = module,
        .linkage = .static,
    });

    if (optimize != .debug) {
        exe.lto = .full;
        exe.link_gc_sections = true;
        exe.link_function_sections = true;
        exe.link_data_sections = true;
    }

    b.installArtifact(exe);

    const build_step = b.step(name, "Build the " ++ name ++ " executable");
    build_step.dependOn(&exe.step);

    const run_step = b.step("run-" ++ name, "Run the " ++ name ++ " executable");
    const run_cmd = b.addRunArtifact(exe);
    run_step.dependOn(&run_cmd.step);
    run_cmd.step.dependOn(b.getInstallStep());
    run_cmd.addPassthruArgs();

    return module;
}

const std = @import("std");
const glyphs = @import("sable/glyphs.zig");
const manifest = @import("build.zig.zon");
