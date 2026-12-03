//! recomp/ir.zig — IR própria do Lemon Native (comum aos dois backends
//! emit_zig e emit_arm64). Modelo: por enquanto linear (uma lista de ops por
//! bloco), o suficiente para validar o pipeline. SSA/otimizações vêm depois.
const std = @import("std");

pub const Reg = enum(u8) { eax, ecx, edx, ebx, esp, ebp, esi, edi, eip, eflags };

/// Largura de acesso: byte(1), word(2) ou dword(4).
pub const Width = enum(u3) { b8 = 1, b16 = 2, b32 = 4 };

/// Operando de memória do guest: [base + index*scale + disp].
pub const Mem = struct { base: ?Reg = null, index: ?Reg = null, scale: u2 = 0, disp: i32 = 0 };

/// Operando genérico (registrador, imediato ou memória).
/// `breg`/`hreg` modelam os registradores de 8 bits (al/cl/dl/bl e ah/ch/dh/bh),
/// referenciando o registrador de 32 bits cujo byte baixo/alto acessam.
pub const Operand = union(enum) {
    reg: Reg,
    breg: Reg, // byte baixo de Reg (al, cl, dl, bl)
    hreg: Reg, // byte alto de Reg (ah, ch, dh, bh)
    imm: u32,
    mem: Mem,
};

/// Operações binárias (dst = dst OP src), com flags semânticas depois.
pub const BinKind = enum(u8) { add, sub, and_, or_, xor, cmp, mov, test_, lea, imul, adc, sbb };
pub const ShiftKind = enum(u8) { shl, shr, sar };
/// Operações unárias (not = ~x, neg = -x). Ambas definem flags ZF/SF.
pub const UnaryKind = enum(u8) { not_, neg };
pub const MulDivKind = enum(u8) { mul, imul, div, idiv };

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
    bin: struct { kind: BinKind, dst: Operand, src: Operand, w: Width = .b32 },
    /// inc/dec de um operando
    incdec: struct { dst: Operand, is_inc: bool, w: Width = .b32 },
    /// deslocamentos: dst = dst SHIFT amount
    shift: struct { kind: ShiftKind, dst: Operand, amount: u8, w: Width = .b32 },
    /// unaria: dst = NOT/NEG dst (com largura)
    unary: struct { kind: UnaryKind, dst: Operand, w: Width = .b32 },
    /// FPU x87: `op` = opcode D8..DF; `reg` = campo reg do ModRM (seleciona a
    /// operação); se `mem` != null, é a forma de memória (fld/fstp/fadd m32/m64…),
    /// senão a forma de registrador (st(0)..st(7) via `reg`).
    fpu: struct { op: u8, modrm: u8, mem: ?Mem = null },
    /// mul/div/imul/idiv (grupo 3): EDX:EAX (ou DX:AX) = produto/divisão.
    muldiv: struct { kind: MulDivKind, src: Operand, w: Width = .b32 },
    /// shld/shrd: dst = (dst:src) << or >> amount (amount=0xFE usa CL).
    shxd: struct { left: bool, dst: Operand, src: Operand, amount: u8 },
    /// não faz nada
    nop,
    /// jmp relativo (destino absoluto do guest)
    jmp: u32,
    /// jecxz rel (salta se ECX == 0)
    jecxz: u32,
    /// loop/loope/loopne: kind 0=loopne,1=loope,2=loop
    loop: struct { kind: u8, target: u32 },
    /// call relativo
    call: u32,
    /// ret
    ret,
    /// ret imm16 (desempilha e soma imm16 ao esp)
    ret_n: u16,
    /// leave (esp = ebp; pop ebp)
    leave,
    /// enter imm16, imm8 (cria frame de pilha)
    enter: struct { frame: u16, nesting: u8 },
    /// empilha/desempilha EFLAGS
    pushfd,
    popfd,
    /// sahf (AH → flags SF/ZF/AF/PF/CF) e lahf (flags → AH)
    sahf,
    lahf,
    /// direção das instruções de string: cld (DF=0) / std (DF=1)
    cld,
    std_dir,
    /// call indireto (operando em mem/reg)
    call_ind: Operand,
    /// jmp indireto
    jmp_ind: Operand,
    /// dst(reg) = zero/sign-extend de r/m8|16
    movzx: struct { dst: Reg, src: Operand, signed: bool, byte: bool },
    /// troca dois registradores
    xchg: struct { a: Reg, b: Reg },
    /// xchg de operandos (reg/mem), com largura
    xchg_op: struct { a: Operand, b: Operand, w: Width = .b32 },
    /// edx:eax = sign-extend(eax)
    cdq,
    /// eax = sign-extend(ax)
    cwde,
    /// empilha/desempilha todos os registradores (pushad/popad)
    pushad,
    popad,
    /// setcc r/m8 (condição → 0/1)
    setcc: struct { cc: u8, dst: Operand },
    /// cmovcc reg, r/m
    cmov: struct { cc: u8, dst: Reg, src: Operand },
    /// rep movs (true=dword, false=byte): copia ecx vezes [esi]->[edi]
    rep_movs: bool,
    /// rep stos (true=dword, false=byte): preenche [edi] com al/eax, ecx vezes
    rep_stos: bool,
    /// rep cmps (true=dword, false=byte): compara [esi] com [edi], ecx vezes;
    /// ao fim, ecx=0 e ESI/EDI avançam; flags = resultado da última comparação.
    rep_cmps: bool,
    /// rep scas (true=dword, false=byte): compara al/eax com [edi], ecx vezes.
    rep_scas: bool,
    /// deslocamento de saltos condicionais (cc, destino)
    jcc: struct { cc: u8, target: u32 },
    /// empilha registrador
    push_reg: Reg,
    /// desempilha registrador
    pop_reg: Reg,
    /// empilha imediato
    push_imm: u32,
    /// empilha o valor de um operando (r/m)
    push_op: Operand,
};

pub const Block = struct {
    guest_addr: u32,
    ops: std.ArrayListUnmanaged(Op) = .{},

    pub fn deinit(self: *Block, a: std.mem.Allocator) void {
        self.ops.deinit(a);
    }
};

test "ir op size is bounded" {
    try std.testing.expect(@sizeOf(Op) <= 104);
}
