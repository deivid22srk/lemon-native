//! ports/madagascar/tools/run_tool.zig — executa o EntryPoint real do Game.exe no
//! interpretador (fallback do DECISIONS D9) com dispatch de imports Win32 via IAT.
//!   zig build run-game -- <Game.exe> [max_steps]
//!
//! Mecânica: cada import vira um "stub" num região de shims; a IAT é preenchida
//! com esses endereços. Quando o EIP cai num stub, logamos (dll!nome) e retornamos
//! — é assim que se descobre a sequência de chamadas do jogo e o que falta shimar.
const std = @import("std");
const recomp = @import("recomp");

const IMAGE_SIZE: usize = 0x0300_0000; // 48 MiB (imagem + shims + pilha)
const SHIM_BASE: u32 = 0x0200_0000;    // região dos stubs de import
const SHIM_SLOT: u32 = 16;

const Import = struct { iat_va: u32, dll: []const u8, name: []const u8, ordinal: ?u16 };
var imports: std.ArrayListUnmanaged(Import) = .{};

fn onImport(ctx: ?*anyopaque, f: recomp.pe.Pe.ImportedFunc) void {
    const a: std.mem.Allocator = @as(*const std.mem.Allocator, @ptrCast(@alignCast(ctx.?))).*;
    const dll = a.dupe(u8, f.dll) catch return;
    const name = a.dupe(u8, f.name) catch return;
    imports.append(a, .{ .iat_va = f.iat_rva, .dll = dll, .name = name, .ordinal = f.ordinal }) catch {};
}

fn shimIndex(eip: u32, n: usize) ?usize {
    if (eip < SHIM_BASE) return null;
    const idx = (eip - SHIM_BASE) / SHIM_SLOT;
    if (idx < n) return @intCast(idx);
    return null;
}

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    const a = gpa.allocator();
    const args = try std.process.argsAlloc(a);
    defer std.process.argsFree(a, args);
    if (args.len < 2) { std.debug.print("uso: run-game <Game.exe> [max_steps]\n", .{}); return; }
    const max_steps: u64 = if (args.len >= 3) (std.fmt.parseInt(u64, args[2], 0) catch 5000) else 5000;

    const data = try std.fs.cwd().readFileAlloc(a, args[1], 64 * 1024 * 1024);
    defer a.free(data);
    var p = try recomp.pe.Pe.parse(a, data);
    defer p.deinit();
    const text = p.find(".text") orelse return error.NoText;
    const base = p.image_base + text.virtual_address;
    const code = data[text.pointer_to_raw_data .. text.pointer_to_raw_data + text.size_of_raw_data];

    var alloc_ptr = a;
    p.parseImports(@ptrCast(&alloc_ptr), onImport);

    const mem = try a.alloc(u8, IMAGE_SIZE);
    defer a.free(mem);
    @memset(mem, 0);
    for (p.sections) |s| {
        const n = @min(s.size_of_raw_data, s.virtual_size);
        if (s.pointer_to_raw_data + n <= data.len) {
            @memcpy(mem[p.image_base + s.virtual_address ..][0..n], data[s.pointer_to_raw_data .. s.pointer_to_raw_data + n]);
        }
    }

    // Preenche a IAT com os endereços dos stubs.
    for (imports.items, 0..) |imp, i| {
        const slot_va = SHIM_BASE + @as(u32, @intCast(i)) * SHIM_SLOT;
        const iat_addr = p.image_base + imp.iat_va;
        std.mem.writeInt(u32, mem[iat_addr..][0..4], slot_va, .little);
    }
    std.debug.print("imports resolvidos: {d} stubs em 0x{x}\n", .{ imports.items.len, SHIM_BASE });

    var lf = recomp.lift_x86.Lifter{ .code = code, .base_va = base };
    var cpu = recomp.interp.Cpu{ .eip = p.image_base + p.entry_point, .mem = .{ .buf = mem } };
    cpu.regs[4] = @intCast(IMAGE_SIZE - 0x1000); // pilha
    cpu.regs[5] = cpu.regs[4];

    var hits: std.StringHashMapUnmanaged(u32) = .{};
    defer hits.deinit(a);

    std.debug.print("executando EntryPoint 0x{x:0>8} (max {d} passos)\n", .{ cpu.eip, max_steps });
    var steps: u64 = 0;
    var last_import: []const u8 = "";
    while (steps < max_steps) : (steps += 1) {
        // chegou num stub de import?
        if (shimIndex(cpu.eip, imports.items.len)) |idx| {
            const imp = imports.items[idx];
            const name = imp.name.len > 0 and imp.name[0] != 0;
            const key: []const u8 = if (name) imp.name else "<ordinal>";
            last_import = key;
            const e = hits.getOrPut(a, key) catch null;
            if (e) |entry| {
                if (!entry.found_existing) entry.value_ptr.* = 0;
                entry.value_ptr.* += 1;
            }
            if (cpu.regs[4] < IMAGE_SIZE - 4) {
                const ret = std.mem.readInt(u32, mem[cpu.regs[4]..][0..4], .little);
                cpu.regs[4] +%= 4;
                cpu.eip = ret;
            } else break;
            continue;
        }
        const rva = cpu.eip -% base;
        if (rva >= code.len) {
            std.debug.print("EIP fora do .text: 0x{x:0>8}\n", .{cpu.eip});
            break;
        }
        var blk = recomp.ir.Block{ .guest_addr = cpu.eip };
        defer blk.deinit(a);
        const sz = lf.liftOne(a, &blk, rva) catch {
            std.debug.print("PAROU em 0x{x:0>8} (opcode 0x{x:0>2} não suportado)\n", .{ cpu.eip, code[rva] });
            break;
        };
        cpu.eip +%= @intCast(sz);
        for (blk.ops.items) |op| cpu.exec(op);
    }

    std.debug.print("passos: {d} | imports chamados: {d} únicos\n", .{ steps, hits.count() });
    std.debug.print("EIP final: 0x{x:0>8} | EAX={x} ESP={x}\n", .{ cpu.eip, cpu.regs[0], cpu.regs[4] });
    std.debug.print("última import: {s}\n", .{last_import});
    var it = hits.iterator();
    var n: usize = 0;
    std.debug.print("--- imports vistos (top) ---\n", .{});
    while (it.next()) |e| : (n += 1) {
        if (n >= 25) break;
        std.debug.print("  {s} × {d}\n", .{ e.key_ptr.*, e.value_ptr.* });
    }
}
