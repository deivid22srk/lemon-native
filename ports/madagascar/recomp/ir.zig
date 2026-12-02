//! recomp/ir.zig — IR própria do Lemon Native (comum aos dois backends
//! emit_zig e emit_arm64). Modelo: por enquanto linear (uma lista de ops por
//! bloco), o suficiente para validar o pipeline. SSA/otimizações vêm depois.
const std = @import("std");

pub const Reg = enum(u8) { eax, ecx, edx, ebx, esp, ebp, esi, edi, eip, eflags };

pub const Op = union(enum) {
    /// reg = imm
    set: struct { dst: Reg, imm: u32 },
    /// reg = reg + imm
    add_imm: struct { dst: Reg, imm: u32 },
    /// reg = reg - imm
    sub_imm: struct { dst: Reg, imm: u32 },
    /// reg = reg & imm
    and_imm: struct { dst: Reg, imm: u32 },
    /// reg = reg << imm
    shl_imm: struct { dst: Reg, imm: u8 },
    /// compara (define flags) — usado por cmp reg,imm
    cmp_imm: struct { a: Reg, imm: u32 },
    /// não faz nada
    nop,
    /// jmp relativo (destino absoluto do guest)
    jmp: u32,
    /// call relativo
    call: u32,
    /// ret
    ret,
    /// deslocamento de saltos condicionais (cc, destino)
    jcc: struct { cc: u8, target: u32 },
    /// empilha registrador
    push_reg: Reg,
    /// desempilha registrador
    pop_reg: Reg,
    /// empilha imediato
    push_imm: u32,
};

pub const Block = struct {
    guest_addr: u32,
    ops: std.ArrayListUnmanaged(Op) = .{},

    pub fn deinit(self: *Block, a: std.mem.Allocator) void {
        self.ops.deinit(a);
    }
};

test "ir op size is bounded" {
    try std.testing.expect(@sizeOf(Op) <= 16);
}
