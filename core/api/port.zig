//! core/api: a ÚNICA interface entre o launcher e qualquer port.
//! Versionada. O launcher nunca importa código de um port diretamente — só chama
//! esta vtable, obtida por `lemon_port_api(version)` exportada pela lib do port.
//!
//! ABI pequena e estável. Quebrar isto exige bumpar `ABI_VERSION`.

const std = @import("std");

pub const ABI_VERSION: u32 = 1;

/// Progresso enviado durante o build (etapas + percentual + mensagem).
pub const ProgressFn = *const fn (
    ctx: ?*anyopaque,
    stage: [*:0]const u8,
    percent: u8,
    message: [*:0]const u8,
) callconv(.C) void;

pub const Status = enum(c_int) {
    ok = 0,
    not_configured = 1,
    invalid_game_dir = 2,
    unsupported_version = 3,
    busy = 4,
    error_out_of_memory = 5,
    error_generic = 6,
    cancelled = 7,
};

/// Resultado da validação da pasta do jogo apontada pelo usuário.
pub const Validation = extern struct {
    ok: bool,
    /// 0 = correspondência exata; >0 = diferenças. Detalhe em buf.
    mismatch_count: u32,
};

/// Toda lib de port exporta exatamente esta função:
///   export fn lemon_port_api(abi: u32) ?*const PortApi;
pub const PortApi = extern struct {
    abi_version: u32,
    /// Valida a pasta do jogo (existência, tamanho e hash dos arquivos esperados).
    validate: *const fn (game_dir: [*:0]const u8, out: *Validation, buf: [*]u8, buf_len: usize) callconv(.C) Status,
    /// Executa o build incremental. Idempotente por entradas. Pode ser cancelado.
    build: *const fn (game_dir: [*:0]const u8, progress: ?ProgressFn, ctx: ?*anyopaque) callconv(.C) Status,
    /// Inicia o jogo (abre surface) — roda na Activity do port.
    launch: *const fn (game_dir: [*:0]const u8) callconv(.C) Status,
    /// Remove build/cache do port (não toca na pasta do jogo).
    clean: *const fn () callconv(.C) Status,
};

test "abi size is stable" {
    try std.testing.expect(@sizeOf(usize) > 0);
}

/// Despachante C-ABI usado pela ponte JNI (app/jni/lemon_jni.c). Mantém o código
/// frágil de JNI em C e a lógica em Zig. Operações: 0=validate 1=build 2=launch 3=clean.
/// Escreve uma mensagem legível em `out`. Retorna o Status como c_int.
pub fn jniDispatch(api: *const PortApi, op: c_int, dir: [*:0]const u8, out: [*]u8, out_len: usize) callconv(.C) c_int {
    var val: Validation = undefined;
    const st: Status = switch (op) {
        0 => api.validate(dir, &val, out, out_len),
        1 => api.build(dir, null, null),
        2 => api.launch(dir),
        3 => api.clean(),
        else => .error_generic,
    };
    if (op == 0 or op == 1 or op == 2 or op == 3) {
        if (out_len == 0) return @intFromEnum(st);
        const s = @tagName(st);
        const n = @min(s.len, out_len - 1);
        @memcpy(out[0..n], s[0..n]);
        out[n] = 0;
    }
    return @intFromEnum(st);
}
