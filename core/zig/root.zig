//! core/zig: utilitários compartilhados e ESTÁVEIS entre ports.
//! Regra: nada específico de um jogo aqui. Se é específico de Madagascar, vai em
//! ports/madagascar/. Isto aqui é reutilizável por qualquer port.
const std = @import("std");

pub const log = @import("log.zig");
pub const hash = @import("hash.zig");
pub const jobqueue = @import("jobqueue.zig");
pub const vmem = @import("vmem.zig");
pub const zip = @import("zip.zig");
pub const cache = @import("cache.zig");

test {
    std.testing.refAllDecls(@This());
}
