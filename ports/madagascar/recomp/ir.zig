//! recomp/ir.zig — IR própria do Lemon Native (comum aos dois backends
//! emit_zig e emit_arm64). Modelo: por enquanto linear (uma lista de ops por
//! bloco), o suficiente para validar o pipeline. SSA/otimizações vêm depois.
const std = @import("std");

pub const Reg = enum(u8) { eax, ecx, edx, ebx, esp, ebp, esi, edi, eip, eflags };

/// Operando de memória do guest: [base + index*scale + disp].
pub const Mem = struct { base: ?Reg = null, index: ?Reg = null, scale: u2 = 0, disp: i32 = 0 };

/// Operando genérico (registrador, imediato ou memória).
pub const Operand = union(enum) {
    reg: Reg,
    imm: u32,
    mem: Mem,
};

/// Operações binárias (dst = dst OP src), com flags semânticas depois.
pub const BinKind = enum(u8) { add, sub, and_, or_, xor, cmp, mov, test_, lea };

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
    /// dst = dst (OP) src, forma geral com operandos
    bin: struct { kind: BinKind, dst: Operand, src: Operand },
    /// inc/dec de um operando
    incdec: struct { dst: Operand, is_inc: bool },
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
    try std.testing.expect(@sizeOf(Op) <= 48);
}
