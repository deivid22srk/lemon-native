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
    pub fn rd16(self: Mem, a: u32) u16 {
        if (@as(usize, a) + 2 > self.buf.len) return 0;
        return std.mem.readInt(u16, self.buf[a..][0..2], .little);
    }
    pub fn wr16(self: Mem, a: u32, v: u16) void {
        if (@as(usize, a) + 2 > self.buf.len) return;
        std.mem.writeInt(u16, self.buf[a..][0..2], v, .little);
    }
};

pub const Cpu = struct {
    regs: [8]u32 = [_]u32{0} ** 8, // eax,ecx,edx,ebx,esp,ebp,esi,edi
    eip: u32,
    zf: bool = false, sf: bool = false, cf: bool = false, of: bool = false,
    df: bool = false, // direção das instruções de string (0 = crescente)
    mem: Mem,
    steps: u64 = 0,
    // FPU x87: pilha de 8 registradores double + topo + status word.
    st: [8]f64 = [_]f64{0} ** 8,
    ftop: u3 = 0,
    fsw: u16 = 0, // status word (C0-C3 + top)
    fcw: u16 = 0x037F, // control word (round nearest, 64-bit precision)

    fn stGet(self: *Cpu, i: u3) f64 { return self.st[(@as(usize, self.ftop) + i) & 7]; }
    fn stSet(self: *Cpu, i: u3, v: f64) void { self.st[(@as(usize, self.ftop) + i) & 7] = v; }
    fn fpush(self: *Cpu, v: f64) void {
        self.ftop = self.ftop -% 1;
        self.st[self.ftop & 7] = v;
    }
    fn fpop(self: *Cpu) f64 {
        const v = self.st[self.ftop & 7];
        self.ftop = self.ftop +% 1;
        return v;
    }
    fn fswSet(self: *Cpu, base: u16) void {
        // Preserva os condition codes C0-C3 (mask 0x4700) e define TOP (bits 11-13).
        self.fsw = (base & 0x4700) | (@as(u16, self.ftop) << 11);
    }
    /// Define C0/C2/C3 a partir de uma comparação (como o x87 faz).
    fn fcmpSet(self: *Cpu, a: f64, b: f64) void {
        var c: u16 = 0;
        if (std.math.isNan(a) or std.math.isNan(b)) {
            c = 0x4500; // C0=C2=C3=1 (unordered)
        } else if (a > b) {
            c = 0;
        } else if (a < b) {
            c = 0x0100; // C0=1
        } else {
            c = 0x4000; // C3=1
        }
        self.fsw = (self.fsw & ~@as(u16, 0x4700)) | c | (@as(u16, self.ftop) << 11);
    }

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

    /// FPU x87 — subconjunto sólido usado pela RenderWare (ver docs/RUNTIME.md).
    /// `op` = D8..DF; `reg` = campo reg do ModRM; `mem` != null = forma de memória.
    /// mul/imul/div/idiv (grupo 3). Resultado em EDX:EAX (ou DX:AX p/ 16 bits).
    fn execMulDiv(self: *Cpu, kind: ir.MulDivKind, src_op: ir.Operand, w: ir.Width) void {
        const a = self.readOpW(src_op, w);
        switch (w) {
            .b8 => {
                const al: u8 = @truncate(self.regs[0]);
                switch (kind) {
                    .mul, .imul => {
                        const prod: u16 = @as(u16, al) *% @as(u8, @truncate(a));
                        self.regs[0] = (self.regs[0] & 0xFFFF_FF00) | (prod & 0xFF);
                        self.regs[0] = (self.regs[0] & 0xFFFF_00FF) | ((@as(u32, prod >> 8) & 0xFF) << 8); // AH
                    },
                    .div, .idiv => {
                        const ax: u16 = @truncate(self.regs[0]);
                        const d: u8 = @truncate(a);
                        if (d != 0) {
                            const q = ax / d;
                            const r = ax % d;
                            self.regs[0] = (self.regs[0] & 0xFFFF_FF00) | @as(u32, q);
                            self.regs[0] = (self.regs[0] & 0xFFFF_00FF) | (@as(u32, r) << 8);
                        }
                    },
                }
            },
            .b16 => {
                const ax: u16 = @truncate(self.regs[0]);
                switch (kind) {
                    .mul, .imul => {
                        const prod: u32 = @as(u32, ax) *% @as(u16, @truncate(a));
                        self.regs[0] = (self.regs[0] & 0xFFFF_0000) | (prod & 0xFFFF);
                        self.regs[2] = (self.regs[2] & 0xFFFF_0000) | (prod >> 16);
                    },
                    .div, .idiv => {
                        const dx: u16 = @truncate(self.regs[2]);
                        const d: u16 = @truncate(a);
                        const dividend: u32 = (@as(u32, dx) << 16) | ax;
                        if (d != 0) {
                            self.regs[0] = (self.regs[0] & 0xFFFF_0000) | (dividend / d);
                            self.regs[2] = (self.regs[2] & 0xFFFF_0000) | (dividend % d);
                        }
                    },
                }
            },
            .b32 => {
                switch (kind) {
                    .mul => {
                        const prod: u64 = @as(u64, self.regs[0]) * @as(u64, a);
                        self.regs[0] = @truncate(prod);
                        self.regs[2] = @truncate(prod >> 32);
                    },
                    .imul => {
                        const sa: i64 = @as(i32, @bitCast(self.regs[0]));
                        const sb: i64 = @as(i32, @bitCast(a));
                        const prod: i64 = sa *% sb;
                        self.regs[0] = @bitCast(@as(i32, @truncate(prod)));
                        self.regs[2] = @bitCast(@as(i32, @truncate(prod >> 32)));
                    },
                    .div => {
                        if (a != 0) {
                            const dividend: u64 = (@as(u64, self.regs[2]) << 32) | self.regs[0];
                            self.regs[0] = @truncate(dividend / a);
                            self.regs[2] = @truncate(dividend % a);
                        }
                    },
                    .idiv => {
                        if (a != 0) {
                            const dividend: i64 = @bitCast((@as(u64, self.regs[2]) << 32) | self.regs[0]);
                            const d: i64 = @as(i32, @bitCast(a));
                            const q = @divTrunc(dividend, d);
                            const r = @rem(dividend, d);
                            self.regs[0] = @bitCast(@as(i32, @truncate(q)));
                            self.regs[2] = @bitCast(@as(i32, @truncate(r)));
                        }
                    },
                }
            },
        }
    }

    /// FPU x87 — subconjunto sólido usado pela RenderWare. A forma (mem/registrador)    /// e a operação dependem do byte ModRM completo.
    fn execFpu(self: *Cpu, op: u8, modrm: u8, mem_opt: ?ir.Mem) void {
        const mod: u2 = @intCast(modrm >> 6);
        const reg: u3 = @intCast((modrm >> 3) & 7);
        const i: u3 = @intCast(modrm & 7);
        const is_mem = (mod != 3);
        const mem = mem_opt;

        const loadF = struct {
            fn f(m: ir.Mem, c: *Cpu, dword: bool) f64 {
                const a = c.eff_addr(m);
                if (dword) return @as(f32, @bitCast(c.mem.rd32(a)));
                const lo = c.mem.rd32(a);
                const hi = c.mem.rd32(a +% 4);
                return @bitCast(@as(u64, lo) | (@as(u64, hi) << 32));
            }
        }.f;
        const storeF = struct {
            fn f(m: ir.Mem, c: *Cpu, dword: bool, v: f64) void {
                const a = c.eff_addr(m);
                if (dword) {
                    const f32v: f32 = @floatCast(v);
                    c.mem.wr32(a, @bitCast(f32v));
                } else {
                    const bits: u64 = @bitCast(v);
                    c.mem.wr32(a, @truncate(bits));
                    c.mem.wr32(a +% 4, @truncate(bits >> 32));
                }
            }
        }.f;
        const loadI = struct {
            fn f(m: ir.Mem, c: *Cpu, word: bool) f64 {
                const a = c.eff_addr(m);
                if (word) {
                    const w16: u16 = @as(u16, c.mem.rd8(a)) | (@as(u16, c.mem.rd8(a +% 1)) << 8);
                    return @floatFromInt(@as(i16, @bitCast(w16)));
                }
                return @floatFromInt(@as(i32, @bitCast(c.mem.rd32(a))));
            }
        }.f;
        const storeI = struct {
            fn f(m: ir.Mem, c: *Cpu, word: bool, v: f64) void {
                const a = c.eff_addr(m);
                if (word) {
                    const iv: i16 = @intFromFloat(v);
                    const u: u16 = @bitCast(iv);
                    c.mem.wr8(a, @truncate(u));
                    c.mem.wr8(a +% 1, @truncate(u >> 8));
                } else {
                    const iv: i32 = @intFromFloat(v);
                    c.mem.wr32(a, @bitCast(iv));
                }
            }
        }.f;

        switch (op) {
            0xD8 => if (is_mem) {
                const v = loadF(mem.?, self, true);
                switch (reg) {
                    0 => self.stSet(0, self.stGet(0) + v),
                    1 => self.stSet(0, self.stGet(0) * v),
                    2 => self.fcmpSet(self.stGet(0), v),
                    3 => { self.fcmpSet(self.stGet(0), v); _ = self.fpop(); },
                    4 => self.stSet(0, self.stGet(0) - v),
                    5 => self.stSet(0, v - self.stGet(0)),
                    6 => self.stSet(0, self.stGet(0) / v),
                    7 => self.stSet(0, v / self.stGet(0)),
                }
            } else switch (reg) {
                0 => self.stSet(0, self.stGet(0) + self.stGet(i)),
                1 => self.stSet(0, self.stGet(0) * self.stGet(i)),
                2 => self.fcmpSet(self.stGet(0), self.stGet(i)),
                3 => { self.fcmpSet(self.stGet(0), self.stGet(i)); _ = self.fpop(); },
                4 => self.stSet(0, self.stGet(0) - self.stGet(i)),
                5 => self.stSet(0, self.stGet(i) - self.stGet(0)),
                6 => self.stSet(0, self.stGet(0) / self.stGet(i)),
                7 => self.stSet(0, self.stGet(i) / self.stGet(0)),
            },
            0xD9 => if (is_mem) {
                switch (reg) {
                    0 => self.fpush(loadF(mem.?, self, true)),
                    2 => storeF(mem.?, self, true, self.stGet(0)),
                    3 => { storeF(mem.?, self, true, self.stGet(0)); _ = self.fpop(); },
                    4 => {}, // fldenv (aprox)
                    5 => self.fcw = @truncate(self.mem.rd16(self.eff_addr(mem.?))), // fldcw (LEITURA)
                    6 => {}, // fnstenv
                    7 => self.mem.wr16(self.eff_addr(mem.?), self.fcw), // fnstcw (ESCRITA)
                    else => {},
                }
            } else switch (modrm) {
                0xC0...0xC7 => self.fpush(self.stGet(i)), // fld st(i)
                0xC8...0xCF => { const t = self.stGet(i); self.stSet(i, self.stGet(0)); self.stSet(0, t); }, // fxch
                0xD0 => {}, // fnop
                0xE0 => { self.stSet(0, -self.stGet(0)); }, // fchs
                0xE1 => { self.stSet(0, @abs(self.stGet(0))); }, // fabs
                0xE4 => { self.fcmpSet(self.stGet(0), 0.0); }, // ftst
                0xE5 => {}, // fxam
                0xE8 => self.fpush(1.0), // fld1
                0xE9 => self.fpush(3.321928094887362), // fldl2t = log2(10)
                0xEA => self.fpush(1.4426950408889634), // fldl2e = log2(e)
                0xEB => self.fpush(3.141592653589793), // fldpi
                0xEC => self.fpush(0.3010299956639812), // fldlg2 = log10(2)
                0xED => self.fpush(0.6931471805599453), // fldln2 = ln(2)
                0xEE => self.fpush(0.0), // fldz
                0xF0 => self.stSet(0, std.math.pow(f64, 2.0, self.stGet(0)) - 1.0), // f2xm1
                0xF1 => { // fyl2x: st(1) = st(1)*log2(st(0)); pop
                    const r = self.stGet(1) * (std.math.log2(self.stGet(0)));
                    _ = self.fpop();
                    self.stSet(0, r);
                },
                0xF2 => { // fptan: st(0)=tan, push 1.0
                    const r = std.math.tan(self.stGet(0));
                    self.stSet(0, r);
                    self.fpush(1.0);
                },
                0xF3 => { // fpatan: st(1) = atan2(st(1), st(0)); pop
                    const r = std.math.atan2(self.stGet(1), self.stGet(0));
                    _ = self.fpop();
                    self.stSet(0, r);
                },
                0xF4 => { // fxtract: st(0)=exponent, push mantissa
                    const v = self.stGet(0);
                    const e = @floor(std.math.log2(@abs(v)));
                    self.stSet(0, e);
                    self.fpush(v / std.math.pow(f64, 2.0, e));
                },
                0xF5 => {}, 0xF6 => {}, 0xF7 => {}, // fprem1/fdecstp/fincstp
                0xF8 => { // fprem: st(0) = st(0) - trunc(st(0)/st(1))*st(1) (aproximado simples)
                    const a = self.stGet(0);
                    const b = self.stGet(1);
                    if (b != 0) self.stSet(0, @rem(a, b));
                },
                0xF9 => self.stSet(0, self.stGet(1) * std.math.log2(self.stGet(0) + 1.0)), // fyl2xp1
                0xFA => self.stSet(0, @sqrt(self.stGet(0))), // fsqrt
                0xFB => { // fsincos: st(0)=sin, push cos
                    const v = self.stGet(0);
                    self.stSet(0, std.math.sin(v));
                    self.fpush(std.math.cos(v));
                },
                0xFC => self.stSet(0, @round(self.stGet(0))), // frndint
                0xFD => self.stSet(0, self.stGet(0) * std.math.pow(f64, 2.0, @round(self.stGet(1)))), // fscale
                0xFE => self.stSet(0, std.math.sin(self.stGet(0))), // fsin
                0xFF => self.stSet(0, std.math.cos(self.stGet(0))), // fcos
                else => {},
            },
            0xDA => if (is_mem) {
                const v = loadI(mem.?, self, false);
                switch (reg) {
                    0 => self.stSet(0, self.stGet(0) + v),
                    1 => self.stSet(0, self.stGet(0) * v),
                    4 => self.stSet(0, self.stGet(0) - v),
                    5 => self.stSet(0, v - self.stGet(0)),
                    6 => self.stSet(0, self.stGet(0) / v),
                    7 => self.stSet(0, v / self.stGet(0)),
                    else => {},
                }
            } else switch (modrm) {
                0xC0...0xC7 => { self.stSet(i, self.stGet(i) + self.stGet(0)); _ = self.fpop(); }, // faddp (DA)
                else => {
                    // fcmov (DA C0..DF) e fucompp (DA E9)
                    if (modrm == 0xE9) { _ = self.fpop(); _ = self.fpop(); }
                },
            },
            0xDB => if (is_mem) {
                switch (reg) {
                    0 => self.fpush(loadI(mem.?, self, false)),
                    2 => storeI(mem.?, self, false, self.stGet(0)),
                    3 => { storeI(mem.?, self, false, self.stGet(0)); _ = self.fpop(); },
                    5 => self.fpush(loadF(mem.?, self, false)),
                    7 => { storeF(mem.?, self, false, self.stGet(0)); _ = self.fpop(); },
                    else => {},
                }
            } else switch (modrm) {
                0xE0 => {}, // fneni
                0xE2 => { // fnclex
                },
                0xE3 => {}, // fninit
                0xE4 => {}, // fnsetpm
                else => {},
            },
            0xDC => if (is_mem) {
                const v = loadF(mem.?, self, false);
                switch (reg) {
                    0 => self.stSet(0, self.stGet(0) + v),
                    1 => self.stSet(0, self.stGet(0) * v),
                    2 => self.fcmpSet(self.stGet(0), v),
                    3 => { self.fcmpSet(self.stGet(0), v); _ = self.fpop(); },
                    4 => self.stSet(0, self.stGet(0) - v),
                    5 => self.stSet(0, v - self.stGet(0)),
                    6 => self.stSet(0, self.stGet(0) / v),
                    7 => self.stSet(0, v / self.stGet(0)),
                }
            } else switch (reg) {
                // dst é st(i) (não st(0)): st(i) = st(i) OP st(0), operandos invertidos
                0 => self.stSet(i, self.stGet(i) + self.stGet(0)),
                1 => self.stSet(i, self.stGet(i) * self.stGet(0)),
                2 => self.fcmpSet(self.stGet(i), self.stGet(0)),
                3 => { self.fcmpSet(self.stGet(i), self.stGet(0)); _ = self.fpop(); },
                4 => self.stSet(i, self.stGet(i) - self.stGet(0)),
                5 => self.stSet(i, self.stGet(0) - self.stGet(i)),
                6 => self.stSet(i, self.stGet(i) / self.stGet(0)),
                7 => self.stSet(i, self.stGet(0) / self.stGet(i)),
            },
            0xDD => if (is_mem) {
                switch (reg) {
                    0 => self.fpush(loadF(mem.?, self, false)),
                    1 => {}, // fisttp m64int (aprox)
                    2 => storeF(mem.?, self, false, self.stGet(0)),
                    3 => { storeF(mem.?, self, false, self.stGet(0)); _ = self.fpop(); },
                    4 => {}, 5 => {}, 6 => {},
                    7 => self.mem.wr32(self.eff_addr(mem.?), self.fcw),
                }
            } else switch (modrm) {
                0xC0...0xC7 => {}, // ffree st(i) / fld/fxch
                0xD0 => {}, // fst st(i)
                0xD8 => {}, // fstp st(i)
                0xE0 => { self.stSet(i, -self.stGet(i)); }, // fchs st(i) ~
                0xE8 => {}, // fucom st(i)
                0xE9 => self.fcmpSet(self.stGet(0), self.stGet(i)), // fucomp
                else => {},
            },
            0xDE => if (is_mem) {
                const v = loadI(mem.?, self, true);
                switch (reg) {
                    0 => self.stSet(0, self.stGet(0) + v),
                    1 => self.stSet(0, self.stGet(0) * v),
                    2 => self.fcmpSet(self.stGet(0), v),
                    3 => { self.fcmpSet(self.stGet(0), v); _ = self.fpop(); },
                    4 => self.stSet(0, self.stGet(0) - v),
                    5 => self.stSet(0, v - self.stGet(0)),
                    6 => self.stSet(0, self.stGet(0) / v),
                    7 => self.stSet(0, v / self.stGet(0)),
                }
            } else switch (modrm) {
                0xC0...0xC7 => { self.stSet(i, self.stGet(i) + self.stGet(0)); _ = self.fpop(); }, // faddp
                0xC8...0xCF => { self.stSet(i, self.stGet(i) * self.stGet(0)); _ = self.fpop(); }, // fmulp
                0xD9 => { self.fcmpSet(self.stGet(0), self.stGet(1)); _ = self.fpop(); _ = self.fpop(); }, // fcompp
                0xE0...0xE7 => { self.stSet(i, self.stGet(0) - self.stGet(i)); _ = self.fpop(); }, // fsubrp (DE E0+)
                0xE8...0xEF => { self.stSet(i, self.stGet(i) - self.stGet(0)); _ = self.fpop(); }, // fsubp
                0xF0...0xF7 => { self.stSet(i, self.stGet(0) / self.stGet(i)); _ = self.fpop(); }, // fdivrp
                0xF8...0xFF => { self.stSet(i, self.stGet(i) / self.stGet(0)); _ = self.fpop(); }, // fdivp
                else => {},
            },
            0xDF => if (is_mem) {
                switch (reg) {
                    0 => self.fpush(loadI(mem.?, self, true)),
                    1 => {}, // fisttp m16int
                    2 => storeI(mem.?, self, true, self.stGet(0)),
                    3 => { storeI(mem.?, self, true, self.stGet(0)); _ = self.fpop(); },
                    4 => {}, // fbld
                    5 => self.fpush(loadI(mem.?, self, false)), // fild m64
                    6 => {}, // fbstp
                    7 => { storeI(mem.?, self, false, self.stGet(0)); _ = self.fpop(); },
                }
            } else switch (modrm) {
                0xE0 => self.regs[0] = (self.regs[0] & 0xFFFF_0000) | self.fsw, // fnstsw ax
                0xC0...0xC7 => {}, // ffreep
                0xE8...0xEF => { self.fcmpSet(self.stGet(0), self.stGet(i)); _ = self.fpop(); }, // fucomip
                0xF0...0xF7 => { self.fcmpSet(self.stGet(0), self.stGet(i)); _ = self.fpop(); }, // fcomip
                else => {},
            },
            else => {},
        }
        self.fswSet(self.fsw);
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
            .unary => |u| {                const mask: u32 = switch (u.w) { .b8 => 0xFF, .b16 => 0xFFFF, .b32 => 0xFFFF_FFFF };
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
            .muldiv => |m| self.execMulDiv(m.kind, m.src, m.w),
            .shxd => |s| {
                const amount: u5 = @intCast(if (s.amount == 0xFE) (self.regs[1] & 31) else (s.amount & 31));
                if (amount != 0) {
                    const dstv = self.readOpW(s.dst, .b32);
                    const srcv = self.readOpW(s.src, .b32);
                    const inv: u5 = @intCast(32 - @as(u6, amount));
                    const r: u32 = if (s.left)
                        (dstv << amount) | (srcv >> inv)
                    else
                        (dstv >> amount) | (srcv << inv);
                    self.writeOpW(s.dst, r, .b32);
                    self.setFlagsArithW(r, .b32);
                }
            },
            .fpu => |f| self.execFpu(f.op, f.modrm, f.mem),
            .jmp => |t| self.eip = t,
            .jecxz => |t| { if (self.regs[1] == 0) self.eip = t; },
            .loop => |l| {
                self.regs[1] -%= 1;
                const take = switch (l.kind) {
                    0 => self.regs[1] != 0 and !self.zf, // loopne
                    1 => self.regs[1] != 0 and self.zf, // loope
                    else => self.regs[1] != 0, // loop
                };
                if (take) self.eip = l.target;
            },
            .call => |t| { self.push(self.eip); self.eip = t; },
            .ret => self.eip = self.pop(),
            .ret_n => |n| { self.eip = self.pop(); self.regs[4] +%= n; },
            .leave => { self.regs[4] = self.regs[5]; self.regs[5] = self.pop(); },
            .enter => |e| {
                self.push(self.regs[5]);
                const frame_top = self.regs[4];
                if (e.nesting > 0) {
                    var i: u8 = 1;
                    while (i < e.nesting) : (i += 1) {
                        self.regs[5] -%= 4;
                        self.push(self.mem.rd32(self.regs[5]));
                    }
                    self.push(frame_top);
                }
                self.regs[5] = frame_top;
                self.regs[4] -%= e.frame;
            },
            .pushfd => { const f: u32 = (if (self.cf) @as(u32, 1) else 0) | (if (self.zf) @as(u32, 0x40) else 0) | (if (self.sf) @as(u32, 0x80) else 0); self.push(f | 0x202); },
            .popfd => { const f = self.pop(); self.cf = (f & 1) != 0; self.zf = (f & 0x40) != 0; self.sf = (f & 0x80) != 0; },
            .sahf => {
                const ah: u8 = @truncate(self.regs[0] >> 8);
                self.sf = (ah & 0x80) != 0;
                self.zf = (ah & 0x40) != 0;
                self.cf = (ah & 0x01) != 0;
            },
            .lahf => {
                var ah: u32 = 0x02;
                if (self.sf) ah |= 0x80;
                if (self.zf) ah |= 0x40;
                if (self.cf) ah |= 0x01;
                self.regs[0] = (self.regs[0] & 0xFFFF_00FF) | (ah << 8);
            },
            .cld => self.df = false,
            .std_dir => self.df = true,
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
            .xchg_op => |x| {
                const t = self.readOpW(x.a, x.w);
                self.writeOpW(x.a, self.readOpW(x.b, x.w), x.w);
                self.writeOpW(x.b, t, x.w);
            },
            .cdq => {
                const sign: u32 = if ((self.regs[0] & 0x8000_0000) != 0) 0xFFFF_FFFF else 0;
                self.regs[2] = sign;
            },
            .cwde => {
                self.regs[0] = @bitCast(@as(i32, @as(i16, @bitCast(@as(u16, @truncate(self.regs[0]))))));
            },
            .pushad => {
                const esp0 = self.regs[4];
                self.push(self.regs[0]); self.push(self.regs[1]); self.push(self.regs[2]); self.push(self.regs[3]);
                self.push(esp0);         // ESP no início do pushad
                self.push(self.regs[5]); self.push(self.regs[6]); self.push(self.regs[7]);
            },
            .popad => {
                // Ordem: EDI,ESI,EBP,(ESP ignorado),EBX,EDX,ECX,EAX.
                self.regs[7] = self.pop();
                self.regs[6] = self.pop();
                self.regs[5] = self.pop();
                _ = self.pop(); // descarta o ESP salvo (não restaura o ESP)
                self.regs[3] = self.pop();
                self.regs[2] = self.pop();
                self.regs[1] = self.pop();
                self.regs[0] = self.pop();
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
                const step: i32 = if (dword) 4 else 1;
                while (n != 0) : (n -= 1) {
                    if (dword) self.mem.wr32(self.regs[7], self.mem.rd32(self.regs[6])) else self.mem.wr8(self.regs[7], self.mem.rd8(self.regs[6]));
                    const d: u32 = @bitCast(if (self.df) -step else step);
                    self.regs[6] +%= d;
                    self.regs[7] +%= d;
                }
                self.regs[1] = 0;
            },
            .rep_stos => |dword| {
                var n = self.regs[1];
                const step: i32 = if (dword) 4 else 1;
                while (n != 0) : (n -= 1) {
                    if (dword) self.mem.wr32(self.regs[7], self.regs[0]) else self.mem.wr8(self.regs[7], @truncate(self.regs[0]));
                    self.regs[7] +%= @bitCast(if (self.df) -step else step);
                }
                self.regs[1] = 0;
            },
            .rep_cmps => |dword| {
                const step: i32 = if (dword) 4 else 1;
                while (self.regs[1] != 0) : (self.regs[1] -= 1) {
                    const a: u32 = if (dword) self.mem.rd32(self.regs[6]) else self.mem.rd8(self.regs[6]);
                    const b: u32 = if (dword) self.mem.rd32(self.regs[7]) else self.mem.rd8(self.regs[7]);
                    _ = self.binApplyW(.cmp, a, b, if (dword) .b32 else .b8);
                    const d: u32 = @bitCast(if (self.df) -step else step);
                    self.regs[6] +%= d;
                    self.regs[7] +%= d;
                    if (a != b) break; // repz pára na primeira diferença
                }
            },
            .rep_scas => |dword| {
                const step: i32 = if (dword) 4 else 1;
                while (self.regs[1] != 0) : (self.regs[1] -= 1) {
                    const a: u32 = if (dword) self.regs[0] else (self.regs[0] & 0xFF);
                    const b: u32 = if (dword) self.mem.rd32(self.regs[7]) else self.mem.rd8(self.regs[7]);
                    _ = self.binApplyW(.cmp, a, b, if (dword) .b32 else .b8);
                    self.regs[7] +%= @bitCast(if (self.df) -step else step);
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
