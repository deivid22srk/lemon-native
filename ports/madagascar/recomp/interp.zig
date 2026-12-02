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
    fn readOp(self: *Cpu, o: ir.Operand) u32 {
        return switch (o) {
            .reg => |r| self.g(r),
            .imm => |v| v,
            .mem => |m| self.mem.rd32(self.eff_addr(m)),
        };
    }
    fn writeOp(self: *Cpu, o: ir.Operand, v: u32) void {
        switch (o) {
            .reg => |r| self.setr(r, v),
            .imm => {},
            .mem => |m| self.mem.wr32(self.eff_addr(m), v),
        }
    }
    fn setFlagsArith(self: *Cpu, r: u32) void {
        self.zf = r == 0;
        self.sf = (r & 0x8000_0000) != 0;
    }

    pub fn push(self: *Cpu, v: u32) void {
        self.regs[4] -%= 4;
        self.mem.wr32(self.regs[4], v);
    }
    pub fn pop(self: *Cpu) u32 {
        const v = self.mem.rd32(self.regs[4]);
        self.regs[4] +%= 4;
        return v;
    }

    fn binApply(self: *Cpu, kind: ir.BinKind, a: u32, b: u32) u32 {
        return switch (kind) {
            .add => blk: { const r = a +% b; self.cf = r < a; self.of = ((a ^ r) & (b ^ r) & 0x8000_0000) != 0; self.setFlagsArith(r); break :blk r; },
            .sub, .cmp => blk: { const r = a -% b; self.cf = a < b; self.of = ((a ^ b) & (a ^ r) & 0x8000_0000) != 0; self.setFlagsArith(r); break :blk r; },
            .and_ => blk: { const r = a & b; self.cf = false; self.of = false; self.setFlagsArith(r); break :blk r; },
            .or_ => blk: { const r = a | b; self.cf = false; self.of = false; self.setFlagsArith(r); break :blk r; },
            .xor => blk: { const r = a ^ b; self.cf = false; self.of = false; self.setFlagsArith(r); break :blk r; },
            .test_ => blk: { const r = a & b; self.cf = false; self.of = false; self.setFlagsArith(r); break :blk r; },
            .mov => b,
            .lea => b, // efetivo já calculado em readOp? não: lea usa endereço
            .imul => blk: { const r = a *% b; self.of = (b != 0 and (r / b) != a); self.cf = self.of; self.setFlagsArith(r); break :blk r; },
        };
    }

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
                    _ = self.binApply(b.kind, self.readOp(b.dst), self.readOp(b.src));
                } else {
                    const r = self.binApply(b.kind, self.readOp(b.dst), self.readOp(b.src));
                    self.writeOp(b.dst, r);
                }
            },
            .incdec => |d| {
                const v = self.readOp(d.dst);
                const r = if (d.is_inc) v +% 1 else v -% 1;
                self.writeOp(d.dst, r);
                self.setFlagsArith(r);
            },
            .shift => |s| {
                const v = self.readOp(s.dst);
                const sh: u5 = @intCast(if (s.amount == 0xFF) (self.regs[1] & 31) else (s.amount & 31));
                const r: u32 = switch (s.kind) {
                    .shl => v << sh,
                    .shr => v >> sh,
                    .sar => @bitCast(@as(i32, @bitCast(v)) >> sh),
                };
                self.writeOp(s.dst, r);
                self.setFlagsArith(r);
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
