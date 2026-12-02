//! recomp/emit_zig.zig — backend de DIAGNÓSTICO: emite Zig legível a partir da IR.
//! É o "Opção A" do DECISIONS D4 (emit_zig) — serve para depurar o lifter e
//! comparar semântica. O backend de produção (emit_arm64) emite código AOT.
const std = @import("std");
const ir = @import("ir.zig");

pub const Emitter = struct {
    w: std.ArrayListUnmanaged(u8) = .{},

    pub fn init() Emitter { return .{}; }
    pub fn deinit(self: *Emitter, a: std.mem.Allocator) void { self.w.deinit(a); }
    pub fn source(self: *const Emitter) []const u8 { return self.w.items; }

    fn regName(r: ir.Reg) []const u8 {
        return switch (r) {
            .eax => "0", .ecx => "1", .edx => "2", .ebx => "3",
            .esp => "4", .ebp => "5", .esi => "6", .edi => "7",
            .eip => "8", .eflags => "9",
        };
    }

    pub fn emitBlock(self: *Emitter, a: std.mem.Allocator, b: *const ir.Block) !void {
        try self.w.writer(a).print(
            "// guest 0x{x:0>8}\npub fn block(regs: *[16]u32) void {{\n", .{b.guest_addr});
        for (b.ops.items) |op| {
            switch (op) {
                .set => |s| try self.w.writer(a).print("    regs[{s}] = 0x{x:0>8};\n", .{ regName(s.dst), s.imm }),
                .add_imm => |s| try self.w.writer(a).print("    regs[{s}] +%= 0x{x:0>8};\n", .{ regName(s.dst), s.imm }),
                .sub_imm => |s| try self.w.writer(a).print("    regs[{s}] -%= 0x{x:0>8};\n", .{ regName(s.dst), s.imm }),
                .and_imm => |s| try self.w.writer(a).print("    regs[{s}] &= 0x{x:0>8};\n", .{ regName(s.dst), s.imm }),
                .shl_imm => |s| try self.w.writer(a).print("    regs[{s}] <<= {d};\n", .{ regName(s.dst), s.imm }),
                .cmp_imm => |s| try self.w.writer(a).print("    _cmp(regs[{s}], 0x{x:0>8});\n", .{ regName(s.a), s.imm }),
                .nop => try self.w.appendSlice(a, "    // nop\n"),
                .jmp => |t| try self.w.writer(a).print("    return @jmp(0x{x:0>8});\n", .{t}),
                .call => |t| try self.w.writer(a).print("    _call(0x{x:0>8});\n", .{t}),
                .ret => try self.w.appendSlice(a, "    return;\n"),
                .ret_n => |n| try self.w.writer(a).print("    return _ret_n({d});\n", .{n}),
                .leave => try self.w.appendSlice(a, "    _leave();\n"),
                .pushfd => try self.w.appendSlice(a, "    _pushfd();\n"),
                .popfd => try self.w.appendSlice(a, "    _popfd();\n"),
                .jcc => |s| try self.w.writer(a).print("    if (_cc({d})) return @jmp(0x{x:0>8});\n", .{ s.cc, s.target }),
                .push_reg => |r| try self.w.writer(a).print("    _push(regs[{s}]);\n", .{regName(r)}),
                .pop_reg => |r| try self.w.writer(a).print("    regs[{s}] = _pop();\n", .{regName(r)}),
                .push_imm => |v| try self.w.writer(a).print("    _push(0x{x:0>8});\n", .{v}),
                .push_op => try self.w.appendSlice(a, "    _push_op();\n"),
                .call_ind => try self.w.appendSlice(a, "    _call_ind();\n"),
                .jmp_ind => try self.w.appendSlice(a, "    return _jmp_ind();\n"),
                .movzx => |m| try self.w.writer(a).print("    regs[{s}] = _extend({d}, {d});\n", .{ regName(m.dst), @intFromBool(m.signed), @intFromBool(m.byte) }),
                .xchg => |x| try self.w.writer(a).print("    _xchg({s}, {s});\n", .{ regName(x.a), regName(x.b) }),
                .cdq => try self.w.appendSlice(a, "    _cdq();\n"),
                .pushad => try self.w.appendSlice(a, "    _pushad();\n"),
                .popad => try self.w.appendSlice(a, "    _popad();\n"),
                .setcc => |s| try self.w.writer(a).print("    _setcc({d});\n", .{s.cc}),
                .cmov => |c| try self.w.writer(a).print("    if (_cc({d})) regs[{s}] = _src();\n", .{ c.cc, regName(c.dst) }),
                .rep_movs => |d| try self.w.writer(a).print("    _rep_movs({d});\n", .{@intFromBool(d)}),
                .rep_stos => |d| try self.w.writer(a).print("    _rep_stos({d});\n", .{@intFromBool(d)}),
            }
        }
        try self.w.appendSlice(a, "}\n");
    }
};
