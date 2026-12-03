const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const api_mod = b.addModule("api", .{ .root_source_file = b.path("core/api/port.zig") });
    const core_mod = b.addModule("core", .{ .root_source_file = b.path("core/zig/root.zig") });
    const recomp_mod = b.addModule("recomp", .{ .root_source_file = b.path("ports/madagascar/recomp/root.zig") });
    const runtime_mod = b.addModule("runtime", .{ .root_source_file = b.path("ports/madagascar/runtime/root.zig") });
    runtime_mod.addImport("core", core_mod);
    runtime_mod.addImport("recomp", recomp_mod);
    runtime_mod.addImport("api", api_mod);
    const gfx_mod = b.addModule("gfx", .{ .root_source_file = b.path("ports/madagascar/gfx/root.zig") });
    gfx_mod.addImport("core", core_mod);

    const is_android = target.result.os.tag == .linux and target.result.abi == .android;

    // NDK: define o sysroot para o alvo Android (libc + headers).
    const ndk_path = b.option([]const u8, "ndk", "Caminho do Android NDK");
    if (ndk_path) |ndk| {
        b.sysroot = b.fmt("{s}/toolchains/llvm/prebuilt/linux-x86_64/sysroot", .{ndk});
    }

    const port_names = [_][]const u8{"madagascar"};
    for (port_names) |name| {
        const lib = b.addSharedLibrary(.{
            .name = b.fmt("lemon_{s}", .{name}),
            .root_source_file = b.path(b.fmt("ports/{s}/port.zig", .{name})),
            .target = target,
            .optimize = optimize,
            .pic = true,
        });
        lib.root_module.addImport("api", api_mod);
        lib.root_module.addImport("core", core_mod);
        lib.root_module.addImport("recomp", recomp_mod);

        if (is_android) {
            // Ponte JNI (C) — só no alvo Android. O C usa apenas JNIEnv + extern,
            // então NÃO linkamos libc (o bionic entra em runtime pelo app).
            lib.addCSourceFile(.{ .file = b.path("app/jni/lemon_jni.c"), .flags = &.{"-fPIC"} });
            if (ndk_path) |ndk| {
                const inc = b.fmt("{s}/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include", .{ndk});
                const arch_dir = switch (target.result.cpu.arch) {
                    .aarch64 => "aarch64-linux-android",
                    .x86_64 => "x86_64-linux-android",
                    else => "aarch64-linux-android",
                };
                lib.addIncludePath(.{ .cwd_relative = inc });
                lib.addIncludePath(.{ .cwd_relative = b.fmt("{s}/{s}", .{ inc, arch_dir }) });
            }
        }

        b.installArtifact(lib);
        // Instala também no layout que o Gradle espera como jniLibs.
        const abi_dir = if (target.result.cpu.arch == .aarch64) "arm64-v8a" else "x86_64";
        const copy = b.addInstallFileWithDir(
            lib.getEmittedBin(),
            .{ .custom = b.fmt("../zig-out/android/{s}", .{abi_dir}) },
            b.fmt("liblemon_{s}.so", .{name}),
        );
        b.getInstallStep().dependOn(&copy.step);
    }

    const core_tests = b.addTest(.{ .root_source_file = b.path("core/zig/root.zig"), .target = target, .optimize = optimize });
    const run_core_tests = b.addRunArtifact(core_tests);
    const recomp_tests = b.addTest(.{ .root_source_file = b.path("ports/madagascar/recomp/root.zig"), .target = target, .optimize = optimize });
    const run_recomp_tests = b.addRunArtifact(recomp_tests);
    const runtime_tests = b.addTest(.{ .root_source_file = b.path("ports/madagascar/runtime/root.zig"), .target = target, .optimize = optimize });
    runtime_tests.root_module.addImport("core", core_mod);
    runtime_tests.root_module.addImport("recomp", recomp_mod);
    const run_runtime_tests = b.addRunArtifact(runtime_tests);
    const test_step = b.step("test", "Roda os testes do core e do recomp");
    test_step.dependOn(&run_core_tests.step);
    test_step.dependOn(&run_recomp_tests.step);
    test_step.dependOn(&run_runtime_tests.step);

    // Ferramenta de dev: `zig build lift -- <Game.exe>` roda PE→lift→emit_zig.
    const lift_tool = b.addExecutable(.{
        .name = "lift",
        .root_source_file = b.path("ports/madagascar/tools/lift_tool.zig"),
        .target = target,
        .optimize = optimize,
    });
    lift_tool.root_module.addImport("recomp", recomp_mod);
    const run_lift = b.addRunArtifact(lift_tool);
    if (b.args) |args| run_lift.addArgs(args);
    b.step("lift", "Levanta o Game.exe (PE→IR→Zig)").dependOn(&run_lift.step);

    // Ferramenta de dev: `zig build imports -- <Game.exe>` lista os imports Win32.
    const imp_tool = b.addExecutable(.{
        .name = "imports",
        .root_source_file = b.path("ports/madagascar/tools/imports_tool.zig"),
        .target = target,
        .optimize = optimize,
    });
    imp_tool.root_module.addImport("recomp", recomp_mod);
    const run_imp = b.addRunArtifact(imp_tool);
    if (b.args) |args| run_imp.addArgs(args);
    b.step("imports", "Lista os imports do Game.exe").dependOn(&run_imp.step);

    // Ferramenta de dev: `zig build coverage -- <Game.exe> [max_bytes]`.
    const cov_tool = b.addExecutable(.{
        .name = "coverage",
        .root_source_file = b.path("ports/madagascar/tools/coverage_tool.zig"),
        .target = target,
        .optimize = optimize,
    });
    cov_tool.root_module.addImport("recomp", recomp_mod);
    const run_cov = b.addRunArtifact(cov_tool);
    if (b.args) |args| run_cov.addArgs(args);
    b.step("coverage", "Mede a cobertura do lifter no .text").dependOn(&run_cov.step);

    // Ferramenta: `zig build run-game -- <Game.exe> [max_steps]`.
    const run_game_tool = b.addExecutable(.{
        .name = "run-game",
        .root_source_file = b.path("ports/madagascar/tools/run_tool.zig"),
        .target = target,
        .optimize = optimize,
    });
    run_game_tool.root_module.addImport("recomp", recomp_mod);
    run_game_tool.root_module.addImport("runtime", runtime_mod);
    run_game_tool.root_module.addImport("gfx", gfx_mod);
    const run_game = b.addRunArtifact(run_game_tool);
    if (b.args) |args| run_game.addArgs(args);
    b.step("run-game", "Executa o EntryPoint do Game.exe no interpretador").dependOn(&run_game.step);
}
