//! recomp/lift_x86.zig — decodificador x86 32-bit (subconjunto) → IR.
//! É um micro-lifter HONESTO e parcial: cobre os opcodes usados em testes e no
//! esqueleto de uma função, e marca o resto como `unsupported` (o pipeline real
//! adiciona opcodes iterativamente; ver DECISIONS.md). Não é um x86 completo.
const std = @import("std");
const ir = @import("ir.zig");

pub const Error = error{ Unsupported, Truncated };

// Registradores 32-bit por número (esquema ModRM / opcode B8+rd).
fn reg32(n: u3) ir.Reg {
    return switch (n) {
        0 => .eax, 1 => .ecx, 2 => .edx, 3 => .ebx,
        4 => .esp, 5 => .ebp, 6 => .esi, 7 => .edi,
    };
}

pub const Lifter = struct {
    code: []const u8, // bytes do .text
    base_va: u32,     // VA onde `code[0]` está mapeado

    pub fn read32(self: *const Lifter, off: usize) Error!u32 {
        if (off + 4 > self.code.len) return error.Truncated;
        return std.mem.readInt(u32, self.code[off..][0..4], .little);
    }

    /// Decodifica UMA instrução em `off` (offset relativo a `code`) e faz append
    /// das ops em `b`. Retorna o tamanho consumido.
    pub fn liftOne(self: *const Lifter, a: std.mem.Allocator, b: *ir.Block, off: usize) (Error || std.mem.Allocator.Error)!usize {
        if (off >= self.code.len) return error.Truncated;
        const op = self.code[off];
        switch (op) {
            0x90 => { try b.ops.append(a, .nop); return 1; }, // nop
            0xC3 => { try b.ops.append(a, .ret); return 1; }, // ret
            0xE9 => { // jmp rel32
                const rel = try self.read32(off + 1);
                const target = self.base_va +% @as(u32, @intCast(off)) +% 5 +% rel;
                try b.ops.append(a, .{ .jmp = target });
                return 5;
            },
            0xE8 => { // call rel32
                const rel = try self.read32(off + 1);
                const target = self.base_va +% @as(u32, @intCast(off)) +% 5 +% rel;
                try b.ops.append(a, .{ .call = target });
                return 5;
            },
            0x3D => { const imm = try self.read32(off + 1); try b.ops.append(a, .{ .cmp_imm = .{ .a = .eax, .imm = imm } }); return 5; }, // cmp eax,imm32
            0x05 => { const imm = try self.read32(off + 1); try b.ops.append(a, .{ .add_imm = .{ .dst = .eax, .imm = imm } }); return 5; }, // add eax,imm32
            0x2D => { const imm = try self.read32(off + 1); try b.ops.append(a, .{ .sub_imm = .{ .dst = .eax, .imm = imm } }); return 5; }, // sub eax,imm32
            0x68 => { const imm = try self.read32(off + 1); try b.ops.append(a, .{ .push_imm = imm }); return 5; }, // push imm32
            0x6A => { if (off + 2 > self.code.len) return error.Truncated; const imm: u32 = @as(u32, @bitCast(@as(i32, @as(i8, @bitCast(self.code[off + 1]))))); try b.ops.append(a, .{ .push_imm = imm }); return 2; }, // push imm8 (sext)
            else => {
                // 50+rd: push reg
                if (op >= 0x50 and op <= 0x57) {
                    try b.ops.append(a, .{ .push_reg = reg32(@intCast(op - 0x50)) });
                    return 1;
                }
                // 58+rd: pop reg
                if (op >= 0x58 and op <= 0x5F) {
                    try b.ops.append(a, .{ .pop_reg = reg32(@intCast(op - 0x58)) });
                    return 1;
                }
                // B8+rd: mov reg, imm32
                if (op >= 0xB8 and op <= 0xBF) {
                    const rd: u3 = @intCast(op - 0xB8);
                    const imm = try self.read32(off + 1);
                    try b.ops.append(a, .{ .set = .{ .dst = reg32(rd), .imm = imm } });
                    return 5;
                }
                return error.Unsupported;
            },
        }
    }

    /// Levanta um bloco linear a partir de `start` (RVA) até encontrar ret/jmp ou
    /// um opcode não suportado. Retorna o bloco e o RVA onde parou.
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
            const last_is_ret = b.ops.items[b.ops.items.len - 1] == .ret;
            const last_is_jmp = b.ops.items[b.ops.items.len - 1] == .jmp;
            off += size;
            if (last_is_ret or last_is_jmp) break;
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

test "unsupported opcode stops block" {
    const a = std.testing.allocator;
    const code = [_]u8{ 0x90, 0x0F, 0x0B }; // nop, ud2 (unsupported)
    var lf = Lifter{ .code = &code, .base_va = 0x2000 };
    var res = try lf.liftBlock(a, 0, 16);
    defer res.block.deinit(a);
    try std.testing.expectEqual(@as(usize, 1), res.block.ops.items.len);
}
