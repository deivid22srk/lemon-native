//! runtime/interp.zig — interpretador x86-32 (subconjunto) que executa a IR do
//! lifter. É o *fallback* do DECISIONS D9: permite rodar o código do jogo antes
//! da recompilação AOT completa. Reusa o lifter (decodeModRM etc.), então a
//! cobertura é a mesma de `zig build coverage`.
const std = @import("std");
const ir = @import("ir.zig");

pub const Mem = struct {
    buf: []u8,
    pub fn rd8(self: Mem, a: u32) u8 { return if (a < self.buf.len) self.buf[a] else 0; }
    pub fn wr8(self: Mem, a: u32, v: u8) void { if (a < self.buf.len) self.buf[a] = v; }
    pub fn rd32(self: Mem, a: u32) u32 {
        if (@as(usize, a) + 4 > self.buf.len) return 0;
        return std.mem.readInt(u32, self.buf[a..][0..4], .little);
    }
    pub fn wr32(self: Mem, a: u32, v: u32) void {
        if (@as(usize, a) + 4 > self.buf.len) return;
        std.mem.writeInt(u32, self.buf[a..][0..4], v, .little);
    }
};

pub const Cpu = struct {
    regs: [8]u32 = [_]u32{0} ** 8, // eax,ecx,edx,ebx,esp,ebp,esi,edi
    eip: u32,
    zf: bool = false, sf: bool = false, cf: bool = false, of: bool = false,
    mem: Mem,
    steps: u64 = 0,

    fn g(self: *Cpu, r: ir.Reg) u32 {
        return switch (r) {
            .eax => self.regs[0], .ecx => self.regs[1], .edx => self.regs[2], .ebx => self.regs[3],
            .esp => self.regs[4], .ebp => self.regs[5], .esi => self.regs[6], .edi => self.regs[7],
            .eip => self.eip, .eflags => 0,
        };
    }
    fn setr(self: *Cpu, r: ir.Reg, v: u32) void {
        switch (r) {
            .eax => self.regs[0] = v, .ecx => self.regs[1] = v, .edx => self.regs[2] = v, .ebx => self.regs[3] = v,
            .esp => self.regs[4] = v, .ebp => self.regs[5] = v, .esi => self.regs[6] = v, .edi => self.regs[7] = v,
            .eip => self.eip = v, .eflags => {},
        }
    }

    fn eff_addr(self: *Cpu, m: ir.Mem) u32 {
        var a: u32 = @bitCast(m.disp);
        if (m.base) |b| a +%= self.g(b);
        if (m.index) |i| a +%= self.g(i) << @intCast(m.scale);
        return a;
    }
    pub fn eff_addr_pub(self: *Cpu, m: ir.Mem) u32 { return self.eff_addr(m); }

    /// Lê operand com largura w. Para registradores de 8 bits, `breg`/`hreg`
    /// acessam o byte baixo/alto do registrador de 32 bits correspondente.
    fn readOpW(self: *Cpu, o: ir.Operand, w: ir.Width) u32 {
        const mask: u32 = switch (w) { .b8 => 0xFF, .b16 => 0xFFFF, .b32 => 0xFFFF_FFFF };
        switch (o) {
            .reg => |r| return self.g(r) & mask,
            .breg => |r| return self.g(r) & 0xFF,
            .hreg => |r| return (self.g(r) >> 8) & 0xFF,
            .imm => |v| return v & mask,
            .mem => |m| {
                const a = self.eff_addr(m);
                return switch (w) {
                    .b8 => self.mem.rd8(a),
                    .b16 => @as(u32, self.mem.rd8(a)) | (@as(u32, self.mem.rd8(a +% 1)) << 8),
                    .b32 => self.mem.rd32(a),
                };
            },
        }
    }
    /// Escreve operand com largura w (preserva os demais bits de registradores).
    fn writeOpW(self: *Cpu, o: ir.Operand, v: u32, w: ir.Width) void {
        const mask: u32 = switch (w) { .b8 => 0xFF, .b16 => 0xFFFF, .b32 => 0xFFFF_FFFF };
        switch (o) {
            // registrador de 8 bits: só grava o byte baixo (bits altos preservados)
            .breg => |r| self.setr(r, (self.g(r) & ~@as(u32, 0xFF)) | (v & 0xFF)),
            .hreg => |r| self.setr(r, (self.g(r) & ~@as(u32, 0xFF00)) | ((v & 0xFF) << 8)),
            .reg => |r| {
                // ATENÇÃO: escritas de 8 bits no x86 preservam os bits altos do
                // registrador; o lifter usa `breg`/`hreg` p/ esses casos. Aqui só
                // chega 16/32 bits (ou 8 via mem), então mascara é seguro.
                if (w == .b32) self.setr(r, v) else self.setr(r, (self.g(r) & ~mask) | (v & mask));
            },
            .imm => {},
            .mem => |m| {
                const a = self.eff_addr(m);
                switch (w) {
                    .b8 => self.mem.wr8(a, @truncate(v)),
                    .b16 => { self.mem.wr8(a, @truncate(v)); self.mem.wr8(a +% 1, @truncate(v >> 8)); },
                    .b32 => self.mem.wr32(a, v),
                }
            },
        }
    }

    fn readOp(self: *Cpu, o: ir.Operand) u32 { return self.readOpW(o, .b32); }
    fn writeOp(self: *Cpu, o: ir.Operand, v: u32) void { self.writeOpW(o, v, .b32); }
    fn setFlagsArithW(self: *Cpu, r32: u32, w: ir.Width) void {
        const mask: u32 = switch (w) { .b8 => 0xFF, .b16 => 0xFFFF, .b32 => 0xFFFF_FFFF };
        const r = r32 & mask;
        self.zf = r == 0;
        const sign_bit: u32 = switch (w) { .b8 => 0x80, .b16 => 0x8000, .b32 => 0x8000_0000 };
        self.sf = (r & sign_bit) != 0;
    }
    fn setFlagsArith(self: *Cpu, r: u32) void { self.setFlagsArithW(r, .b32); }

    pub fn push(self: *Cpu, v: u32) void {
        self.regs[4] -%= 4;
        self.mem.wr32(self.regs[4], v);
    }
    pub fn pop(self: *Cpu) u32 {
        const v = self.mem.rd32(self.regs[4]);
        self.regs[4] +%= 4;
        return v;
    }

    fn binApplyW(self: *Cpu, kind: ir.BinKind, a: u32, b: u32, w: ir.Width) u32 {
        const sign_bit: u32 = switch (w) { .b8 => 0x80, .b16 => 0x8000, .b32 => 0x8000_0000 };
        return switch (kind) {
            .add => blk: { const r = a +% b; self.cf = r < a; self.of = ((a ^ r) & (b ^ r) & sign_bit) != 0; self.setFlagsArithW(r, w); break :blk r; },
            .sub, .cmp => blk: { const r = a -% b; self.cf = a < b; self.of = ((a ^ b) & (a ^ r) & sign_bit) != 0; self.setFlagsArithW(r, w); break :blk r; },
            .and_ => blk: { const r = a & b; self.cf = false; self.of = false; self.setFlagsArithW(r, w); break :blk r; },
            .or_ => blk: { const r = a | b; self.cf = false; self.of = false; self.setFlagsArithW(r, w); break :blk r; },
            .xor => blk: { const r = a ^ b; self.cf = false; self.of = false; self.setFlagsArithW(r, w); break :blk r; },
            .test_ => blk: { const r = a & b; self.cf = false; self.of = false; self.setFlagsArithW(r, w); break :blk r; },
            .mov => b,
            .lea => b, // efetivo já calculado? não: lea usa endereço
            .imul => blk: { const r = a *% b; self.of = (b != 0 and (r / b) != a); self.cf = self.of; self.setFlagsArithW(r, w); break :blk r; },
            .adc => blk: {
                const c: u32 = if (self.cf) 1 else 0;
                const r = a +% b +% c;
                self.cf = r < a or (c == 1 and r == a);
                self.of = ((a ^ r) & (b ^ r) & sign_bit) != 0;
                self.setFlagsArithW(r, w);
                break :blk r;
            },
            .sbb => blk: {
                const c: u32 = if (self.cf) 1 else 0;
                const r = a -% b -% c;
                self.cf = a < b or (c == 1 and a == b);
                self.of = ((a ^ b) & (a ^ r) & sign_bit) != 0;
                self.setFlagsArithW(r, w);
                break :blk r;
            },
        };
    }
    fn binApply(self: *Cpu, kind: ir.BinKind, a: u32, b: u32) u32 { return self.binApplyW(kind, a, b, .b32); }

    fn cond(self: *Cpu, cc: u8) bool {
        return switch (cc) {
            0x0 => self.of, 0x1 => !self.of,
            0x2 => self.cf, 0x3 => !self.cf,
            0x4 => self.zf, 0x5 => !self.zf,
            0x6 => self.cf or self.zf, 0x7 => !self.cf and !self.zf,
            0x8 => self.sf, 0x9 => !self.sf,
            0xA => false, 0xB => true, // parity: aproximação
            0xC => self.sf != self.of, 0xD => self.sf == self.of,
            0xE => self.zf or (self.sf != self.of), 0xF => !self.zf and (self.sf == self.of),
            else => false,
        };
    }

    /// Executa uma op da IR. Retorna true se deve continuar.
    pub fn exec(self: *Cpu, op: ir.Op) void {
        switch (op) {
            .set => |s| self.setr(s.dst, s.imm),
            .add_imm => |s| self.setr(s.dst, self.g(s.dst) +% s.imm),
            .sub_imm => |s| self.setr(s.dst, self.g(s.dst) -% s.imm),
            .and_imm => |s| self.setr(s.dst, self.g(s.dst) & s.imm),
            .shl_imm => |s| self.setr(s.dst, self.g(s.dst) << @intCast(s.imm & 31)),
            .cmp_imm => |s| { _ = self.binApply(.cmp, self.g(s.a), s.imm); },
            .bin => |b| {
                if (b.kind == .lea) {
                    // dst = endereço efetivo de src (só faz sentido se src for mem)
                    const addr = switch (b.src) { .mem => |m| self.eff_addr(m), else => self.readOp(b.src) };
                    self.writeOp(b.dst, addr);
                } else if (b.kind == .cmp or b.kind == .test_) {
                    _ = self.binApplyW(b.kind, self.readOpW(b.dst, b.w), self.readOpW(b.src, b.w), b.w);
                } else {
                    const r = self.binApplyW(b.kind, self.readOpW(b.dst, b.w), self.readOpW(b.src, b.w), b.w);
                    self.writeOpW(b.dst, r, b.w);
                }
            },
            .incdec => |d| {
                const v = self.readOpW(d.dst, d.w);
                const mask: u32 = switch (d.w) { .b8 => 0xFF, .b16 => 0xFFFF, .b32 => 0xFFFF_FFFF };
                const r = if (d.is_inc) (v +% 1) & mask else (v -% 1) & mask;
                self.writeOpW(d.dst, r, d.w);
                self.setFlagsArithW(r, d.w);
            },
            .shift => |s| {
                const v = self.readOpW(s.dst, s.w);
                const sh: u5 = @intCast(if (s.amount == 0xFF) (self.regs[1] & 31) else (s.amount & 31));
                const r: u32 = switch (s.kind) {
                    .shl => v << sh,
                    .shr => v >> sh,
                    .sar => @bitCast(@as(i32, @bitCast(v)) >> sh),
                };
                self.writeOpW(s.dst, r, s.w);
                self.setFlagsArithW(r, s.w);
            },
            .unary => |u| {
                const mask: u32 = switch (u.w) { .b8 => 0xFF, .b16 => 0xFFFF, .b32 => 0xFFFF_FFFF };
                const v = self.readOpW(u.dst, u.w);
                const r: u32 = switch (u.kind) {
                    .not_ => (~v) & mask,
                    .neg => (0 -% v) & mask,
                };
                if (u.kind == .neg) self.cf = v != 0;
                self.writeOpW(u.dst, r, u.w);
                self.setFlagsArithW(r, u.w);
            },
            .nop => {},
            .jmp => |t| self.eip = t,
            .call => |t| { self.push(self.eip); self.eip = t; },
            .ret => self.eip = self.pop(),
            .ret_n => |n| { self.eip = self.pop(); self.regs[4] +%= n; },
            .leave => { self.regs[4] = self.regs[5]; self.regs[5] = self.pop(); },
            .pushfd => { const f: u32 = (if (self.cf) @as(u32, 1) else 0) | (if (self.zf) @as(u32, 0x40) else 0) | (if (self.sf) @as(u32, 0x80) else 0); self.push(f | 0x202); },
            .popfd => { const f = self.pop(); self.cf = (f & 1) != 0; self.zf = (f & 0x40) != 0; self.sf = (f & 0x80) != 0; },
            .jcc => |s| { if (self.cond(s.cc)) self.eip = s.target; },
            .push_reg => |r| self.push(self.g(r)),
            .pop_reg => |r| self.setr(r, self.pop()),
            .push_imm => |v| self.push(v),
            .push_op => |o| self.push(self.readOp(o)),
            .call_ind => |o| { self.push(self.eip); self.eip = self.readOp(o); },
            .jmp_ind => |o| self.eip = self.readOp(o),
            .movzx => |m| {
                const v = self.readOp(m.src);
                const r: u32 = if (m.byte)
                    (if (m.signed) @bitCast(@as(i32, @as(i8, @bitCast(@as(u8, @truncate(v)))))) else (v & 0xFF))
                else
                    (if (m.signed) @bitCast(@as(i32, @as(i16, @bitCast(@as(u16, @truncate(v)))))) else (v & 0xFFFF));
                self.setr(m.dst, r);
            },
            .xchg => |x| { const t = self.g(x.a); self.setr(x.a, self.g(x.b)); self.setr(x.b, t); },
            .cdq => {
                const sign: u32 = if ((self.regs[0] & 0x8000_0000) != 0) 0xFFFF_FFFF else 0;
                self.regs[2] = sign;
            },
            .pushad => {
                const order = [_]usize{ 0, 1, 2, 3, 4, 5, 6, 7 }; // eax..edi
                var i: usize = 0;
                while (i < order.len) : (i += 1) self.push(self.regs[order[i]]);
            },
            .popad => {
                var i: usize = 8;
                while (i > 0) { i -= 1; self.regs[i] = self.pop(); }
            },
            .setcc => |s| {
                const v: u32 = if (self.cond(s.cc)) 1 else 0;
                switch (s.dst) {
                    .reg => |r| self.setr(r, v),
                    .breg, .hreg => self.writeOpW(s.dst, v, .b8),
                    .mem => |m| self.mem.wr8(self.eff_addr(m), @intCast(v)),
                    .imm => {},
                }
            },
            .cmov => |c| {
                if (self.cond(c.cc)) self.setr(c.dst, self.readOp(c.src));
            },
            .rep_movs => |dword| {
                var n = self.regs[1];
                const step: u32 = if (dword) 4 else 1;
                while (n != 0) : (n -= 1) {
                    if (dword) self.mem.wr32(self.regs[7], self.mem.rd32(self.regs[6])) else self.mem.wr8(self.regs[7], self.mem.rd8(self.regs[6]));
                    self.regs[6] +%= step;
                    self.regs[7] +%= step;
                }
                self.regs[1] = 0;
            },
            .rep_stos => |dword| {
                var n = self.regs[1];
                const step: u32 = if (dword) 4 else 1;
                while (n != 0) : (n -= 1) {
                    if (dword) self.mem.wr32(self.regs[7], self.regs[0]) else self.mem.wr8(self.regs[7], @truncate(self.regs[0]));
                    self.regs[7] +%= step;
                }
                self.regs[1] = 0;
            },
            .rep_cmps => |dword| {
                const step: u32 = if (dword) 4 else 1;
                while (self.regs[1] != 0) : (self.regs[1] -= 1) {
                    const a: u32 = if (dword) self.mem.rd32(self.regs[6]) else self.mem.rd8(self.regs[6]);
                    const b: u32 = if (dword) self.mem.rd32(self.regs[7]) else self.mem.rd8(self.regs[7]);
                    _ = self.binApplyW(.cmp, a, b, if (dword) .b32 else .b8);
                    self.regs[6] +%= step;
                    self.regs[7] +%= step;
                    if (a != b) break; // repz pára na primeira diferença
                }
            },
            .rep_scas => |dword| {
                const step: u32 = if (dword) 4 else 1;
                while (self.regs[1] != 0) : (self.regs[1] -= 1) {
                    const a: u32 = if (dword) self.regs[0] else (self.regs[0] & 0xFF);
                    const b: u32 = if (dword) self.mem.rd32(self.regs[7]) else self.mem.rd8(self.regs[7]);
                    _ = self.binApplyW(.cmp, a, b, if (dword) .b32 else .b8);
                    self.regs[7] +%= step;
                    if (a != b) break;
                }
            },
        }
    }
};

test "interp: mov eax,42; add eax,8" {
    const buf = try std.testing.allocator.alloc(u8, 0x1000);
    defer std.testing.allocator.free(buf);
    @memset(buf, 0);
    var cpu = Cpu{ .eip = 0, .mem = .{ .buf = buf } };
    cpu.exec(.{ .set = .{ .dst = .eax, .imm = 42 } });
    cpu.exec(.{ .add_imm = .{ .dst = .eax, .imm = 8 } });
    try std.testing.expectEqual(@as(u32, 50), cpu.g(.eax));
    try std.testing.expect(!cpu.zf);
}
