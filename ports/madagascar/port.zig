//! Port Madagascar — implementa core/api/port.zig.
//! TODO(M1+): recomp/ (PE loader + lifter), runtime/ (shims Win32), gfx/ (DXVK glue).
//! Neste marco apenas a ABI e a validação de pasta estão implementadas.
const std = @import("std");
const api = @import("api");
const core = @import("core");

export fn lemon_port_api(abi: u32) ?*const api.PortApi {
    if (abi != api.ABI_VERSION) return null;
    return &port_api;
}

const port_api = api.PortApi{
    .abi_version = api.ABI_VERSION,
    .validate = validate,
    .build = build,
    .launch = launch,
    .clean = clean,
};

fn validate(game_dir: [*:0]const u8, out: *api.Validation, buf: [*]u8, buf_len: usize) callconv(.C) api.Status {
    const dir = std.mem.span(game_dir);
    core.log.info("validate: {s}", .{dir});
    // TODO: checar Game/Game.exe (tam/hash) conforme port.toml. Por ora: existir.
    const exe = std.fs.path.join(std.heap.page_allocator, &.{ dir, "Game", "Game.exe" }) catch return .error_out_of_memory;
    defer std.heap.page_allocator.free(exe);
    std.fs.cwd().access(exe, .{}) catch {
        _ = std.fmt.bufPrint(buf[0..buf_len], "Game/Game.exe não encontrado em {s}", .{dir}) catch {};
        out.* = .{ .ok = false, .mismatch_count = 1 };
        return .invalid_game_dir;
    };
    out.* = .{ .ok = true, .mismatch_count = 0 };
    return .ok;
}

fn build(game_dir: [*:0]const u8, progress: ?api.ProgressFn, ctx: ?*anyopaque) callconv(.C) api.Status {
    _ = progress;
    _ = ctx;
    const dir = std.mem.span(game_dir);
    core.log.info("build: {s} (stub — pipeline em M3)", .{dir});
    return .ok;
}

fn launch(game_dir: [*:0]const u8) callconv(.C) api.Status {
    _ = game_dir;
    return .ok;
}

fn clean() callconv(.C) api.Status {
    return .ok;
}

/// Ponte JNI (ver app/jni/lemon_jni.c). Um símbolo por lib de port.
export fn lemon_jni_dispatch(op: c_int, id: [*:0]const u8, dir: [*:0]const u8, out: [*]u8, out_len: usize) callconv(.C) c_int {
    _ = id;
    return api.jniDispatch(&port_api, op, dir, out, out_len);
}
