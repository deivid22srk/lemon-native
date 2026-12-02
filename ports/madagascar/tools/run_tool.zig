//! ports/madagascar/tools/run_tool.zig — executa o EntryPoint real do Game.exe no
//! interpretador (fallback do DECISIONS D9) e registra imports pendentes.
//!   zig build run-game -- <Game.exe> [max_steps]
const std = @import("std");
const recomp = @import("recomp");

var pending: std.StringHashMapUnmanaged(u32) = .{};

fn reportImport(name: []const u8) void {
    const e = pending.getOrPut(std.heap.page_allocator, name) catch return;
    if (!e.found_existing) e.value_ptr.* = 0;
    e.value_ptr.* += 1;
}

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    const a = gpa.allocator();
    const args = try std.process.argsAlloc(a);
    defer std.process.argsFree(a, args);
    if (args.len < 2) { std.debug.print("uso: run-game <Game.exe> [max_steps]\n", .{}); return; }

    const max_steps: u64 = if (args.len >= 3) (std.fmt.parseInt(u64, args[2], 0) catch 200000) else 200000;

    const data = try std.fs.cwd().readFileAlloc(a, args[1], 64 * 1024 * 1024);
    defer a.free(data);
    var p = try recomp.pe.Pe.parse(a, data);
    defer p.deinit();
    const text = p.find(".text") orelse return error.NoText;
    const base = p.image_base + text.virtual_address;
    const code = data[text.pointer_to_raw_data .. text.pointer_to_raw_data + text.size_of_raw_data];

    // Memória do guest: 16 MiB no endereço 0; a imagem fica em image_base.
    const mem_size: usize = 0x0100_0000 + p.image_base;
    const mem = try a.alloc(u8, mem_size);
    defer a.free(mem);
    @memset(mem, 0);
    // mapeia o PE na memória (seções)
    for (p.sections) |s| {
        const n = @min(s.size_of_raw_data, s.virtual_size);
        if (s.pointer_to_raw_data + n <= data.len) {
            @memcpy(mem[p.image_base + s.virtual_address ..][0..n], data[s.pointer_to_raw_data .. s.pointer_to_raw_data + n]);
        }
    }

    var lf = recomp.lift_x86.Lifter{ .code = code, .base_va = base };
    var cpu = recomp.interp.Cpu{ .eip = p.image_base + p.entry_point, .mem = .{ .buf = mem } };
    // pilha no topo da memória
    cpu.regs[4] = @intCast(mem_size - 0x1000);
    cpu.regs[5] = cpu.regs[4];

    std.debug.print("executando EntryPoint 0x{x:0>8} (max {d} passos)\n", .{ cpu.eip, max_steps });
    var steps: u64 = 0;
    var lifted_ops: u64 = 0;
    var blocked_at: u32 = 0;
    while (steps < max_steps) {
        const rva = cpu.eip - base;
        if (rva >= code.len) { blocked_at = cpu.eip; break; }
        var blk = recomp.ir.Block{ .guest_addr = cpu.eip };
        defer blk.deinit(a);
        // levanta uma instrução por vez (mantém o controle do fluxo)
        const sz = lf.liftOne(a, &blk, rva) catch { blocked_at = cpu.eip; break; };
        if (blk.ops.items.len == 0) { blocked_at = cpu.eip; break; }
        // ponto de retorno = próxima instrução
        cpu.eip +%= @intCast(sz);
        for (blk.ops.items) |op| {
            if (op == .call) reportImport("(call direto)"); // placeholder; imports vêm da IAT
            cpu.exec(op);
        }
        lifted_ops += blk.ops.items.len;
        steps += 1;
    }

    std.debug.print("passos executados : {d}\n", .{steps});
    std.debug.print("ops interpretadas : {d}\n", .{lifted_ops});
    std.debug.print("EIP final         : 0x{x:0>8}\n", .{cpu.eip});
    std.debug.print("EAX={x} ECX={x} EDX={x} EBX={x} ESI={x} EDI={x} ESP={x} EBP={x}\n", .{
        cpu.regs[0], cpu.regs[1], cpu.regs[2], cpu.regs[3], cpu.regs[6], cpu.regs[7], cpu.regs[4], cpu.regs[5],
    });
    if (blocked_at != 0) {
        const rva = blocked_at - base;
        const opb: u8 = if (rva < code.len) code[rva] else 0;
        std.debug.print("PAROU em 0x{x:0>8} (opcode 0x{x:0>2} ainda não suportado)\n", .{ blocked_at, opb });
    }
}
