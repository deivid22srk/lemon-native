//! Port Madagascar — implementa core/api/port.zig.
//! Pipeline de build incremental por estágios (ver docs/DECISIONS.md):
//!   import → analyze → lift → compile → link → verify
//! Cada estágio é idempotente por entrada exata (core.cache). Neste marco,
//! `analyze` já usa o parser PE real; lift/compile/link/verify são stubs honestos.
const std = @import("std");
const api = @import("api");
const core = @import("core");
const recomp = @import("recomp");

const TOOLCHAIN_VERSION = "lemon-0.1.0/zig-0.13";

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

fn exePath(alloc: std.mem.Allocator, dir: []const u8) ![]u8 {
    return std.fs.path.join(alloc, &.{ dir, "Game", "Game.exe" });
}

fn validate(game_dir: [*:0]const u8, out: *api.Validation, buf: [*]u8, buf_len: usize) callconv(.C) api.Status {
    const dir = std.mem.span(game_dir);
    core.log.info("validate: {s}", .{dir});
    const exe = exePath(std.heap.page_allocator, dir) catch return .error_out_of_memory;
    defer std.heap.page_allocator.free(exe);
    std.fs.cwd().access(exe, .{}) catch {
        _ = std.fmt.bufPrint(buf[0..buf_len], "Game/Game.exe não encontrado em {s}", .{dir}) catch {};
        out.* = .{ .ok = false, .mismatch_count = 1 };
        return .invalid_game_dir;
    };
    // Verifica tamanho esperado do port.toml (2 342 912 bytes).
    const st = std.fs.cwd().statFile(exe) catch {
        out.* = .{ .ok = false, .mismatch_count = 1 };
        return .invalid_game_dir;
    };
    if (st.size != 2342912) {
        _ = std.fmt.bufPrint(buf[0..buf_len], "tamanho inesperado de Game.exe: {d} (esperado 2342912)", .{st.size}) catch {};
        out.* = .{ .ok = false, .mismatch_count = 1 };
        return .unsupported_version;
    }
    out.* = .{ .ok = true, .mismatch_count = 0 };
    return .ok;
}

// --- Estágios do build ---------------------------------------------------

const BuildCtx = struct { dir: []const u8, exe: []const u8 };

fn stageImport(ctx: *BuildCtx) !void {
    // Confirma que os arquivos esperados existem (não copia — trabalha em leitura,
    // exceto o output do build, que vai para files/ports/<id>/build).
    std.fs.cwd().access(ctx.exe, .{}) catch return error.MissingInput;
}

fn stageAnalyze(ctx: *BuildCtx) !void {
    const data = try std.fs.cwd().readFileAlloc(std.heap.page_allocator, ctx.exe, 64 * 1024 * 1024);
    defer std.heap.page_allocator.free(data);
    var p = try recomp.pe.Pe.parse(std.heap.page_allocator, data);
    defer p.deinit();
    core.log.info("analyze: PE32 OK, {d} seções, entry 0x{x:0>8}", .{ p.num_sections, p.image_base + p.entry_point });
}

fn stageLift(ctx: *BuildCtx) !void {
    const data = try std.fs.cwd().readFileAlloc(std.heap.page_allocator, ctx.exe, 64 * 1024 * 1024);
    defer std.heap.page_allocator.free(data);
    var p = try recomp.pe.Pe.parse(std.heap.page_allocator, data);
    defer p.deinit();
    const text = p.find(".text") orelse return error.NoText;
    const base = p.image_base + text.virtual_address;
    const code = data[text.pointer_to_raw_data .. text.pointer_to_raw_data + text.size_of_raw_data];
    var lf = recomp.lift_x86.Lifter{ .code = code, .base_va = base };
    const res = lf.liftBlock(std.heap.page_allocator, p.entry_point - text.virtual_address, 24) catch |e| {
        core.log.warn("lift: entry não coberto ainda ({})", .{e});
        return;
    };
    var b = res.block;
    defer b.deinit(std.heap.page_allocator);
    core.log.info("lift: bloco do entry com {d} ops", .{b.ops.items.len});
}

fn stageNoop(ctx: *BuildCtx) !void {
    _ = ctx;
    core.log.info("estágio ainda não implementado (ver STATUS.md)", .{});
}

fn build(game_dir: [*:0]const u8, progress: ?api.ProgressFn, ctx: ?*anyopaque) callconv(.C) api.Status {
    const dir = std.mem.span(game_dir);
    core.log.info("build: {s}", .{dir});

    const a = std.heap.page_allocator;
    const exe = exePath(a, dir) catch return .error_out_of_memory;
    defer a.free(exe);

    var bctx = BuildCtx{ .dir = dir, .exe = exe };
    const inputs = [_][]const u8{ exe, TOOLCHAIN_VERSION };

    // Diretório de cache do port (armazenamento separado — AGENTS.md).
    var cache = core.cache.Cache.init(a, "files/ports/madagascar/build/cache");

    const stages = [_]struct { name: [:0]const u8, cb: *const fn (*BuildCtx) anyerror!void }{
        .{ .name = "import", .cb = stageImport },
        .{ .name = "analyze", .cb = stageAnalyze },
        .{ .name = "lift", .cb = stageLift },
        .{ .name = "compile", .cb = stageNoop },
        .{ .name = "link", .cb = stageNoop },
        .{ .name = "verify", .cb = stageNoop },
    };

    var i: u8 = 0;
    for (stages) |st| {
        const pct: u8 = @intCast(@as(usize, i) * (100 / stages.len));
        if (progress) |p| p(ctx, st.name.ptr, pct, "iniciando");
        cache.runStage(st.name, TOOLCHAIN_VERSION, &inputs, &bctx, st.cb) catch |e| {
            core.log.err("estágio {s} falhou: {}", .{ st.name, e });
            if (progress) |p| p(ctx, st.name.ptr, pct, "erro");
            return .error_generic;
        };
        i += 1;
    }
    if (progress) |p| p(ctx, "done", 100, "concluído");
    return .ok;
}

fn launch(game_dir: [*:0]const u8) callconv(.C) api.Status {
    const dir = std.mem.span(game_dir);
    core.log.info("launch: {s} (runtime/gfx em M4)", .{dir});
    return .ok;
}

fn clean() callconv(.C) api.Status {
    std.fs.cwd().deleteTree("files/ports/madagascar/build") catch {};
    return .ok;
}
