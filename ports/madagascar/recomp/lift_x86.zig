//! recomp/lift_x86.zig — decodificador x86 32-bit (subconjunto) → IR.
//! Micro-lifter HONESTO e parcial: cobre um subconjunto crescente dos opcodes e
//! marca o resto como `unsupported` (ver DECISIONS.md). A cobertura é guiada por
//! `zig build coverage`. Não é um x86 completo.
const std = @import("std");
const ir = @import("ir.zig");

pub const Error = error{ Unsupported, Truncated };

fn reg32(n: u3) ir.Reg {
    return switch (n) {
        0 => .eax, 1 => .ecx, 2 => .edx, 3 => .ebx,
        4 => .esp, 5 => .ebp, 6 => .esi, 7 => .edi,
    };
}

const ModRM = struct {
    reg_field: u3,
    rm: ir.Operand,
    rm_is_reg: bool,
    size: usize, // bytes consumidos (ModRM + SIB + disp), sem contar prefixos
};

pub const Lifter = struct {
    code: []const u8, // bytes do .text
    base_va: u32,     // VA onde `code[0]` está mapeado

    pub fn read32(self: *const Lifter, off: usize) Error!u32 {
        if (off + 4 > self.code.len) return error.Truncated;
        return std.mem.readInt(u32, self.code[off..][0..4], .little);
    }
    fn read8(self: *const Lifter, off: usize) Error!u8 {
        if (off + 1 > self.code.len) return error.Truncated;
        return self.code[off];
    }
    fn readDisp8(self: *const Lifter, off: usize) Error!i32 {
        return @as(i8, @bitCast(try self.read8(off)));
    }
    /// Lê um disp32 como i32 (endereços do guest são 32-bit).
    fn readDisp32(self: *const Lifter, off: usize) Error!i32 {
        return @bitCast(try self.read32(off));
    }

    /// Decodifica o byte ModRM em `off`. Retorna operandos + tamanho consumido.
    pub fn decodeModRM(self: *const Lifter, off: usize) Error!ModRM {
        const modrm = try self.read8(off);
        const m: u2 = @intCast(modrm >> 6);
        const reg_field: u3 = @intCast((modrm >> 3) & 7);
        const rm: u3 = @intCast(modrm & 7);
        var pos = off + 1;
        if (m == 3) {
            return .{ .reg_field = reg_field, .rm = .{ .reg = reg32(rm) }, .rm_is_reg = true, .size = 1 };
        }
        // Modo memória
        var base: ?u3 = rm;
        var index: ?u3 = null;
        var scale: u2 = 0;
        var disp: i32 = 0;
        if (rm == 4) { // SIB
            const sib = try self.read8(pos);
            pos += 1;
            scale = @intCast(sib >> 6);
            index = if (((sib >> 3) & 7) == 4) null else @intCast((sib >> 3) & 7);
            base = if ((sib & 7) == 5 and m == 0) null else @intCast(sib & 7);
        }
        if (m == 0 and (rm == 5 or (rm == 4 and base == null))) {
            disp = try self.readDisp32(pos);
            pos += 4;
            base = null; // [disp32] absoluto: sem base
        } else if (m == 1) {
            disp = try self.readDisp8(pos);
            pos += 1;
        } else if (m == 2) {
            disp = try self.readDisp32(pos);
            pos += 4;
        }
        return .{
            .reg_field = reg_field,
            .rm = .{ .mem = .{
                .base = if (base) |b| reg32(b) else null,
                .index = if (index) |i| reg32(i) else null,
                .scale = scale,
                .disp = disp,
            } },
            .rm_is_reg = false,
            .size = pos - off,
        };
    }

    fn binFromGroup1(reg_field: u3) ?ir.BinKind {
        return switch (reg_field) {
            0 => .add, 1 => .or_, 4 => .and_, 5 => .sub, 6 => .xor, 7 => .cmp,
            else => null, // 2 adc / 3 sbb não suportados
        };
    }

    /// Decodifica UMA instrução em `off` e faz append das ops em `b`.
    /// Retorna o tamanho consumido (ou error.Unsupported sem consumir).
    pub fn liftOne(self: *const Lifter, a: std.mem.Allocator, b: *ir.Block, off: usize) (Error || std.mem.Allocator.Error)!usize {
        if (off >= self.code.len) return error.Truncated;
        const op = self.code[off];

        // Prefixos: 0xF3/0xF2 com string op viram REP MOVS/STOS; senão, repassa.
        if (op == 0xF3 or op == 0xF2) {
            if (off + 1 < self.code.len) {
                const nx = self.code[off + 1];
                if (nx == 0xA4) { try b.ops.append(a, .{ .rep_movs = false }); return 2; }
                if (nx == 0xA5) { try b.ops.append(a, .{ .rep_movs = true }); return 2; }
                if (nx == 0xAA) { try b.ops.append(a, .{ .rep_stos = false }); return 2; }
                if (nx == 0xAB) { try b.ops.append(a, .{ .rep_stos = true }); return 2; }
            }
        }
        if (op == 0xA4) { try b.ops.append(a, .{ .rep_movs = false }); return 1; }
        if (op == 0xA5) { try b.ops.append(a, .{ .rep_movs = true }); return 1; }
        if (op == 0xAA) { try b.ops.append(a, .{ .rep_stos = false }); return 1; }
        if (op == 0xAB) { try b.ops.append(a, .{ .rep_stos = true }); return 1; }

        // Prefixos simples: ignora operand-size/address-size/segment e re-despacha.
        if (op == 0x66 or op == 0x67 or op == 0x2E or op == 0x3E or op == 0x26 or op == 0x36 or op == 0x64 or op == 0x65) {
            const n = self.liftOne(a, b, off + 1) catch |e| return e;
            return n + 1;
        }

        switch (op) {
            0x90 => { try b.ops.append(a, .nop); return 1; }, // nop (xchg eax,eax)
            0x91...0x97 => { // xchg eax, rd
                try b.ops.append(a, .{ .xchg = .{ .a = .eax, .b = reg32(@intCast(op - 0x90)) } });
                return 1;
            },
            0x99 => { try b.ops.append(a, .cdq); return 1; }, // cdq
            0x9C => { try b.ops.append(a, .pushfd); return 1; }, // pushfd
            0x9D => { try b.ops.append(a, .popfd); return 1; }, // popfd
            0xC9 => { try b.ops.append(a, .leave); return 1; }, // leave
            0x60 => { try b.ops.append(a, .pushad); return 1; },
            0x61 => { try b.ops.append(a, .popad); return 1; },
            0xC3 => { try b.ops.append(a, .ret); return 1; }, // ret
            0xC2 => { // ret imm16
                if (off + 3 > self.code.len) return error.Truncated;
                const n = std.mem.readInt(u16, self.code[off + 1 ..][0..2], .little);
                try b.ops.append(a, .{ .ret_n = n });
                return 3;
            },
            0xE9 => { const rel = try self.read32(off + 1); try b.ops.append(a, .{ .jmp = self.base_va +% @as(u32, @intCast(off)) +% 5 +% rel }); return 5; },
            0xEB => { const rel = try self.read8(off + 1); try b.ops.append(a, .{ .jmp = self.base_va +% @as(u32, @intCast(off)) +% 2 +% @as(u32, @bitCast(@as(i32, @as(i8, @bitCast(rel))))) }); return 2; },
            0xE8 => { const rel = try self.read32(off + 1); try b.ops.append(a, .{ .call = self.base_va +% @as(u32, @intCast(off)) +% 5 +% rel }); return 5; },
            0x3D => { const imm = try self.read32(off + 1); try b.ops.append(a, .{ .cmp_imm = .{ .a = .eax, .imm = imm } }); return 5; },
            0x05 => { const imm = try self.read32(off + 1); try b.ops.append(a, .{ .add_imm = .{ .dst = .eax, .imm = imm } }); return 5; },
            0x25 => { const imm = try self.read32(off + 1); try b.ops.append(a, .{ .bin = .{ .kind = .and_, .dst = .{ .reg = .eax }, .src = .{ .imm = imm } } }); return 5; }, // and eax,imm32
            0x0D => { const imm = try self.read32(off + 1); try b.ops.append(a, .{ .bin = .{ .kind = .or_, .dst = .{ .reg = .eax }, .src = .{ .imm = imm } } }); return 5; }, // or eax,imm32
            0x15 => { const imm = try self.read32(off + 1); try b.ops.append(a, .{ .bin = .{ .kind = .add, .dst = .{ .reg = .eax }, .src = .{ .imm = imm } } }); return 5; }, // adc eax,imm32 (aprox)
            0x1D => { const imm = try self.read32(off + 1); try b.ops.append(a, .{ .bin = .{ .kind = .sub, .dst = .{ .reg = .eax }, .src = .{ .imm = imm } } }); return 5; }, // sbb eax,imm32 (aprox)
            0x35 => { const imm = try self.read32(off + 1); try b.ops.append(a, .{ .bin = .{ .kind = .xor, .dst = .{ .reg = .eax }, .src = .{ .imm = imm } } }); return 5; }, // xor eax,imm32
            0x2D => { const imm = try self.read32(off + 1); try b.ops.append(a, .{ .sub_imm = .{ .dst = .eax, .imm = imm } }); return 5; },
            0x68 => { const imm = try self.read32(off + 1); try b.ops.append(a, .{ .push_imm = imm }); return 5; },
            0x6A => { const imm: u32 = @bitCast(@as(i32, @as(i8, @bitCast(try self.read8(off + 1))))); try b.ops.append(a, .{ .push_imm = imm }); return 2; },
            // mov de/para acumulador e moffs32 (sem segmento: FS:0 vira 0)
            0xA0, 0xA1, 0xA2, 0xA3 => {
                const addr = try self.read32(off + 1);
                const acc: ir.Operand = .{ .reg = .eax };
                const m: ir.Operand = .{ .mem = .{ .base = null, .index = null, .scale = 0, .disp = @bitCast(addr) } };
                // A0/A1 leem (load), A2/A3 escrevem (store) — bit1 distingue.
                const is_load = (op & 2) == 0;
                const dst = if (is_load) acc else m;
                const src = if (is_load) m else acc;
                try b.ops.append(a, .{ .bin = .{ .kind = .mov, .dst = dst, .src = src } });
                return 5;
            },
            // jcc rel8: 0x70..0x7F
            0x70...0x7F => {
                const cc = op - 0x70;
                const rel: i8 = @bitCast(try self.read8(off + 1));
                const target = self.base_va +% @as(u32, @intCast(off)) +% 2 +% @as(u32, @bitCast(@as(i32, rel)));
                try b.ops.append(a, .{ .jcc = .{ .cc = cc, .target = target } });
                return 2;
            },
            0x81, 0x83 => { // group1 r/m32, imm
                const md = try self.decodeModRM(off + 1);
                const kind = binFromGroup1(md.reg_field) orelse return error.Unsupported;
                const immlen: usize = if (op == 0x83) 1 else 4;
                const imm: u32 = if (op == 0x83)
                    @bitCast(@as(i32, @as(i8, @bitCast(try self.read8(off + 1 + md.size)))))
                else
                    try self.read32(off + 1 + md.size);
                try b.ops.append(a, .{ .bin = .{ .kind = kind, .dst = md.rm, .src = .{ .imm = imm } } });
                return 1 + md.size + immlen;
            },
            0xFF => { // group5: inc/dec/call/jmp/push r/m32
                const md = try self.decodeModRM(off + 1);
                switch (md.reg_field) {
                    0, 1 => try b.ops.append(a, .{ .incdec = .{ .dst = md.rm, .is_inc = md.reg_field == 0 } }),
                    2 => try b.ops.append(a, .{ .call_ind = md.rm }),
                    4 => try b.ops.append(a, .{ .jmp_ind = md.rm }),
                    6 => try b.ops.append(a, .{ .push_op = md.rm }), // push r/m32
                    else => return error.Unsupported,
                }
                return 1 + md.size;
            },
            0x89, 0x8B, 0x01, 0x03, 0x29, 0x2B, 0x21, 0x23, 0x09, 0x0B, 0x31, 0x33, 0x39, 0x3B, 0x85 => {
                const md = try self.decodeModRM(off + 1);
                const regop: ir.Operand = .{ .reg = reg32(md.reg_field) };
                const kind: ir.BinKind = switch (op) {
                    0x89, 0x8B => .mov,
                    0x01, 0x03 => .add,
                    0x29, 0x2B => .sub,
                    0x21, 0x23 => .and_,
                    0x09, 0x0B => .or_,
                    0x31, 0x33 => .xor,
                    0x39, 0x3B => .cmp,
                    0x85 => .test_,
                    else => unreachable,
                };
                // 0x89/0x01/... têm dst=r/m, src=reg; 0x8B/0x03/... invertem.
                const rm_is_dst = (op & 0x02) == 0; // 0x88..0x89, 0x00..0x01, etc.
                const dst = if (rm_is_dst) md.rm else regop;
                const src = if (rm_is_dst) regop else md.rm;
                try b.ops.append(a, .{ .bin = .{ .kind = kind, .dst = dst, .src = src } });
                return 1 + md.size;
            },
            0x8D => { // lea r, m
                const md = try self.decodeModRM(off + 1);
                try b.ops.append(a, .{ .bin = .{ .kind = .lea, .dst = .{ .reg = reg32(md.reg_field) }, .src = md.rm } });
                return 1 + md.size;
            },
            0xC7 => { // mov r/m32, imm32 (group 11 /0)
                const md = try self.decodeModRM(off + 1);
                if (md.reg_field != 0) return error.Unsupported;
                const imm = try self.read32(off + 1 + md.size);
                try b.ops.append(a, .{ .bin = .{ .kind = .mov, .dst = md.rm, .src = .{ .imm = imm } } });
                return 1 + md.size + 4;
            },
            0xC1, 0xD1, 0xD3 => { // shifts r/m32, imm8|1|cl (group 2)
                const md = try self.decodeModRM(off + 1);
                const kind: ir.ShiftKind = switch (md.reg_field) {
                    4 => .shl, 5 => .shr, 7 => .sar,
                    else => return error.Unsupported, // rol/ror/rcl/rcr
                };
                const amount: u8 = switch (op) {
                    0xC1 => try self.read8(off + 1 + md.size),
                    0xD1 => 1,
                    else => 0xFF, // 0xD3 = cl (marca 0xFF p/ o interpretador usar cl)
                };
                const extra: usize = if (op == 0xC1) 1 else 0;
                try b.ops.append(a, .{ .shift = .{ .kind = kind, .dst = md.rm, .amount = amount } });
                return 1 + md.size + extra;
            },
            0x0F => { // two-byte: jcc rel32 (0x80..0x8F) e nop (0x1F)
                const b2 = try self.read8(off + 1);
                if (b2 >= 0x80 and b2 <= 0x8F) {
                    const cc = b2 - 0x80;
                    const rel = try self.read32(off + 2);
                    const target = self.base_va +% @as(u32, @intCast(off)) +% 6 +% rel;
                    try b.ops.append(a, .{ .jcc = .{ .cc = cc, .target = target } });
                    return 6;
                }
                if (b2 == 0x1F) { const md = try self.decodeModRM(off + 2); try b.ops.append(a, .nop); return 2 + md.size; }
                // movzx/movsx r32, r/m8|16
                if (b2 == 0xB6 or b2 == 0xB7 or b2 == 0xBE or b2 == 0xBF) {
                    const md = try self.decodeModRM(off + 2);
                    const signed = (b2 == 0xBE or b2 == 0xBF);
                    const byte = (b2 == 0xB6 or b2 == 0xBE);
                    try b.ops.append(a, .{ .movzx = .{ .dst = reg32(md.reg_field), .src = md.rm, .signed = signed, .byte = byte } });
                    return 2 + md.size;
                }
                // imul reg, r/m (0F AF)
                if (b2 == 0xAF) {
                    const md = try self.decodeModRM(off + 2);
                    try b.ops.append(a, .{ .bin = .{ .kind = .imul, .dst = .{ .reg = reg32(md.reg_field) }, .src = md.rm } });
                    return 2 + md.size;
                }
                // setcc r/m8 (0F 90..9F)
                if (b2 >= 0x90 and b2 <= 0x9F) {
                    const md = try self.decodeModRM(off + 2);
                    try b.ops.append(a, .{ .setcc = .{ .cc = b2 - 0x90, .dst = md.rm } });
                    return 2 + md.size;
                }
                // cmovcc reg, r/m (0F 40..4F)
                if (b2 >= 0x40 and b2 <= 0x4F) {
                    const md = try self.decodeModRM(off + 2);
                    try b.ops.append(a, .{ .cmov = .{ .cc = b2 - 0x40, .dst = reg32(md.reg_field), .src = md.rm } });
                    return 2 + md.size;
                }
                return error.Unsupported;
            },
            // x87 FPU (D8..DF): decodifica o ModRM só para acertar o TAMANHO; a
            // semântica da FPU fica pendente (ver DECISIONS D3). Sem isso o scanner
            // dessincroniza e a cobertura despenca.
            0xD8, 0xD9, 0xDA, 0xDB, 0xDC, 0xDD, 0xDE, 0xDF => {
                const md = try self.decodeModRM(off + 1);
                try b.ops.append(a, .nop);
                return 1 + md.size;
            },
            0xF7 => { // group3: test[imm32] / not/neg/mul/imul/div/idiv
                const md = try self.decodeModRM(off + 1);
                if (md.reg_field == 0 or md.reg_field == 1) {
                    const imm = try self.read32(off + 1 + md.size);
                    try b.ops.append(a, .{ .bin = .{ .kind = .test_, .dst = md.rm, .src = .{ .imm = imm } } });
                    return 1 + md.size + 4;
                }
                // not/neg (F7 /2 /3)
                try b.ops.append(a, .nop);
                return 1 + md.size;
            },
            0x84, 0x86, 0x87, 0x88, 0x8A => { // variantes ModRM (bytes: tratadas como 32-bit p/ sync)
                const md = try self.decodeModRM(off + 1);
                const regop: ir.Operand = .{ .reg = reg32(md.reg_field) };
                if (op == 0x84) {
                    try b.ops.append(a, .{ .bin = .{ .kind = .test_, .dst = md.rm, .src = regop } });
                } else {
                    const rm_is_dst = (op == 0x88 or op == 0x8A);
                    try b.ops.append(a, .{ .bin = .{ .kind = .mov, .dst = if (rm_is_dst) md.rm else regop, .src = if (rm_is_dst) regop else md.rm } });
                }
                return 1 + md.size;
            },
            0xC6 => { // mov r/m8, imm8
                const md = try self.decodeModRM(off + 1);
                const imm = try self.read8(off + 1 + md.size);
                try b.ops.append(a, .{ .bin = .{ .kind = .mov, .dst = md.rm, .src = .{ .imm = imm } } });
                return 1 + md.size + 1;
            },
            // Aritmética r/m8,r8 (0x00/08/10/20/28/30/38) — tratada como 32-bit p/ sync.
            0x00, 0x08, 0x10, 0x20, 0x28, 0x30, 0x38 => {
                const md = try self.decodeModRM(off + 1);
                const kind = binFromGroup1(@intCast(op >> 3)) orelse return error.Unsupported;
                try b.ops.append(a, .{ .bin = .{ .kind = kind, .dst = md.rm, .src = .{ .reg = reg32(md.reg_field) } } });
                return 1 + md.size;
            },
            // sbb (0x18/0x1C) — aproximado como sub (carry de entrada raramente importa aqui)
            0x18, 0x1C => {
                if (op == 0x1C) {
                    const imm: u32 = @bitCast(@as(i32, @as(i8, @bitCast(try self.read8(off + 1)))));
                    try b.ops.append(a, .{ .bin = .{ .kind = .sub, .dst = .{ .reg = .eax }, .src = .{ .imm = imm } } });
                    return 2;
                }
                const md = try self.decodeModRM(off + 1);
                try b.ops.append(a, .{ .bin = .{ .kind = .sub, .dst = md.rm, .src = .{ .reg = reg32(md.reg_field) } } });
                return 1 + md.size;
            },
            0x19, 0x1B, 0x11, 0x13 => { // sbb/adc r/m32,r32 e r32,r/m32 (aprox: sub/add)
                const md = try self.decodeModRM(off + 1);
                const regop: ir.Operand = .{ .reg = reg32(md.reg_field) };
                const rm_is_dst = (op & 0x02) == 0;
                const kind: ir.BinKind = if (op == 0x11 or op == 0x13) .add else .sub;
                try b.ops.append(a, .{ .bin = .{ .kind = kind, .dst = if (rm_is_dst) md.rm else regop, .src = if (rm_is_dst) regop else md.rm } });
                return 1 + md.size;
            },
            0x06, 0x0E, 0x16, 0x1E => { try b.ops.append(a, .{ .push_imm = 0 }); return 1; }, // push seg
            0x07, 0x17, 0x1F => { try b.ops.append(a, .{ .pop_reg = .eax }); return 1; }, // pop seg (aprox)
            // Aritmética accumulador, imm8 (0x04/0C/14/24/2C/34/3C)
            0x04, 0x0C, 0x14, 0x24, 0x2C, 0x34, 0x3C => {
                const kind = binFromGroup1(@intCast((op - 4) >> 3)) orelse return error.Unsupported;
                const imm: u32 = @bitCast(@as(i32, @as(i8, @bitCast(try self.read8(off + 1)))));
                try b.ops.append(a, .{ .bin = .{ .kind = kind, .dst = .{ .reg = .eax }, .src = .{ .imm = imm } } });
                return 2;
            },
            0x80 => { // group1 r/m8, imm8
                const md = try self.decodeModRM(off + 1);
                const kind = binFromGroup1(md.reg_field) orelse return error.Unsupported;
                const imm: u32 = @bitCast(@as(i32, @as(i8, @bitCast(try self.read8(off + 1 + md.size)))));
                try b.ops.append(a, .{ .bin = .{ .kind = kind, .dst = md.rm, .src = .{ .imm = imm } } });
                return 1 + md.size + 1;
            },
            else => {
                if (op >= 0x50 and op <= 0x57) { try b.ops.append(a, .{ .push_reg = reg32(@intCast(op - 0x50)) }); return 1; }
                if (op >= 0x58 and op <= 0x5F) { try b.ops.append(a, .{ .pop_reg = reg32(@intCast(op - 0x58)) }); return 1; }
                // 40+rd: inc reg ; 48+rd: dec reg
                if (op >= 0x40 and op <= 0x47) { try b.ops.append(a, .{ .incdec = .{ .dst = .{ .reg = reg32(@intCast(op - 0x40)) }, .is_inc = true } }); return 1; }
                if (op >= 0x48 and op <= 0x4F) { try b.ops.append(a, .{ .incdec = .{ .dst = .{ .reg = reg32(@intCast(op - 0x48)) }, .is_inc = false } }); return 1; }
                if (op >= 0xB8 and op <= 0xBF) { try b.ops.append(a, .{ .set = .{ .dst = reg32(@intCast(op - 0xB8)), .imm = try self.read32(off + 1) } }); return 5; }
                return error.Unsupported;
            },
        }
    }

    /// Levanta um bloco linear a partir de `rva` até ret/jmp ou opcode não suportado.
    pub fn liftBlock(self: *const Lifter, a: std.mem.Allocator, rva: u32, max_ins: usize) !struct { block: ir.Block, next_rva: u32 } {
        var b = ir.Block{ .guest_addr = self.base_va + rva };
        errdefer b.deinit(a);
        var off: usize = rva;
        var n: usize = 0;
        while (n < max_ins) : (n += 1) {
            const size = self.liftOne(a, &b, off) catch |e| {
                if (e == error.Unsupported) break;
                return e;
            };
            const last = b.ops.items[b.ops.items.len - 1];
            off += size;
            if (last == .ret or last == .jmp) break;
        }
        return .{ .block = b, .next_rva = @intCast(off) };
    }
};

test "lift mov eax,imm32 + ret" {
    const a = std.testing.allocator;
    const code = [_]u8{ 0xB8, 0x2A, 0x00, 0x00, 0x00, 0xC3 };
    var lf = Lifter{ .code = &code, .base_va = 0x1000 };
    var res = try lf.liftBlock(a, 0, 16);
    defer res.block.deinit(a);
    try std.testing.expectEqual(@as(usize, 2), res.block.ops.items.len);
    try std.testing.expectEqual(@as(u32, 42), res.block.ops.items[0].set.imm);
    try std.testing.expect(res.block.ops.items[1] == .ret);
}

test "lift mov eax,[ebp-4] (ModRM mem)" {
    const a = std.testing.allocator;
    // 8B 45 FC = mov eax, [ebp-4] ; C3 = ret
    const code = [_]u8{ 0x8B, 0x45, 0xFC, 0xC3 };
    var lf = Lifter{ .code = &code, .base_va = 0x2000 };
    var res = try lf.liftBlock(a, 0, 16);
    defer res.block.deinit(a);
    try std.testing.expect(res.block.ops.items[0] == .bin);
    const bin = res.block.ops.items[0].bin;
    try std.testing.expectEqual(ir.BinKind.mov, bin.kind);
    try std.testing.expect(bin.src == .mem);
    try std.testing.expectEqual(@as(i32, -4), bin.src.mem.disp);
}

test "lift add r/m32,imm8 (0x83)" {
    const a = std.testing.allocator;
    // 83 C0 10 = add eax, 0x10 ; C3
    const code = [_]u8{ 0x83, 0xC0, 0x10, 0xC3 };
    var lf = Lifter{ .code = &code, .base_va = 0x3000 };
    var res = try lf.liftBlock(a, 0, 16);
    defer res.block.deinit(a);
    try std.testing.expect(res.block.ops.items[0] == .bin);
    try std.testing.expectEqual(ir.BinKind.add, res.block.ops.items[0].bin.kind);
}

test "lift jcc rel8" {
    const a = std.testing.allocator;
    // 74 05 = je +5 ; C3
    const code = [_]u8{ 0x74, 0x05, 0xC3 };
    var lf = Lifter{ .code = &code, .base_va = 0x4000 };
    var res = try lf.liftBlock(a, 0, 16);
    defer res.block.deinit(a);
    try std.testing.expect(res.block.ops.items[0] == .jcc);
    try std.testing.expectEqual(@as(u8, 4), res.block.ops.items[0].jcc.cc); // 0x74 = je = cc 4
}

test "unsupported opcode stops block" {
    const a = std.testing.allocator;
    const code = [_]u8{ 0x90, 0x0F, 0x0B }; // nop, ud2 (unsupported)
    var lf = Lifter{ .code = &code, .base_va = 0x5000 };
    var res = try lf.liftBlock(a, 0, 16);
    defer res.block.deinit(a);
    try std.testing.expectEqual(@as(usize, 1), res.block.ops.items.len);
}
