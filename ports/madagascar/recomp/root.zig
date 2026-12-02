//! Módulo `recomp` do port Madagascar: PE + IR + lifter + emitters.
//! Ponto único de importação para testes e ferramentas.
pub const pe = @import("pe.zig");
pub const ir = @import("ir.zig");
pub const lift_x86 = @import("lift_x86.zig");
pub const emit_zig = @import("emit_zig.zig");
pub const interp = @import("interp.zig");

test {
    @import("std").testing.refAllDecls(@This());
}
