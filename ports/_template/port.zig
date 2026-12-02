//! Port TEMPLATE — copie ports/_template para ports/<id> e implemente.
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
    _ = game_dir;
    _ = buf;
    _ = buf_len;
    out.* = .{ .ok = false, .mismatch_count = 0 };
    return .not_configured;
}
fn build(game_dir: [*:0]const u8, progress: ?api.ProgressFn, ctx: ?*anyopaque) callconv(.C) api.Status {
    _ = game_dir;
    _ = progress;
    _ = ctx;
    return .ok;
}
fn launch(game_dir: [*:0]const u8) callconv(.C) api.Status {
    _ = game_dir;
    return .ok;
}
fn clean() callconv(.C) api.Status {
    return .ok;
}
