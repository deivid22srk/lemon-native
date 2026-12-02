const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const api_mod = b.addModule("api", .{ .root_source_file = b.path("core/api/port.zig") });
    const core_mod = b.addModule("core", .{ .root_source_file = b.path("core/zig/root.zig") });

    const is_android = target.result.os.tag == .linux and target.result.abi == .android;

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

        if (is_android) {
            // Ponte JNI (C) — só no alvo Android.
            lib.addCSourceFile(.{ .file = b.path("app/jni/lemon_jni.c"), .flags = &.{"-fPIC"} });
            lib.linkLibC();
            // jni.h vem do NDK; ajuste ANDROID_NDK_HOME se necessário.
            if (b.option([]const u8, "ndk", "Caminho do Android NDK")) |ndk| {
                lib.addIncludePath(.{ .cwd_relative = b.fmt("{s}/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include", .{ndk}) });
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
    const test_step = b.step("test", "Roda os testes do core");
    test_step.dependOn(&run_core_tests.step);
}
