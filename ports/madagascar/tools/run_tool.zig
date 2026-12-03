//! ports/madagascar/tools/run_tool.zig — executa o EntryPoint real do Game.exe no
//! interpretador (fallback do DECISIONS D9) com dispatch de imports Win32 via IAT.
//!   zig build run-game -- <Game.exe> [max_steps]
//!
//! Mecânica: cada import vira um "stub" num região de shims; a IAT é preenchida
//! com esses endereços. Quando o EIP cai num stub, logamos (dll!nome) e retornamos
//! — é assim que se descobre a sequência de chamadas do jogo e o que falta shimar.
const std = @import("std");
const recomp = @import("recomp");
const runtime = @import("runtime");
const gfx = @import("gfx");

const IMAGE_SIZE: usize = 0x0800_0000; // 128 MiB (imagem + heap + shims + pilha)
const SHIM_BASE: u32 = 0x0600_0000;    // região dos stubs de import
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
    const trace = std.posix.getenv("LEMON_TRACE") != null;

    const data = try std.fs.cwd().readFileAlloc(a, args[1], 64 * 1024 * 1024);
    defer a.free(data);
    var p = try recomp.pe.Pe.parse(a, data);
    defer p.deinit();
    const text = p.find(".text") orelse return error.NoText;
    const base = p.image_base + text.virtual_address;
    // O interpretador roda o "código" como um único vetor contíguo a partir do
    // início do .text. O jogo também executa `_rwcseg` (código logo após o .text),
    // então cobrimos todo o intervalo de VA contíguo até o fim do último byte do
    // arquivo mapeado (ver PORT.md: seções .text + _rwcseg).
    const code = data[text.pointer_to_raw_data ..];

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
        if (i < 3) std.debug.print("IAT[{d}] {s}!{s} @0x{x:0>8} = 0x{x:0>8}\n", .{ i, imp.dll, imp.name, iat_addr, slot_va });
    }
    std.debug.print("imports resolvidos: {d} stubs em 0x{x}\n", .{ imports.items.len, SHIM_BASE });
    // checagem específica: IAT de GetCommandLineA (chamada em 0x5ca068)
    std.debug.print("verif [0x5ca068] = 0x{x:0>8}\n", .{std.mem.readInt(u32, mem[0x5ca068..][0..4], .little)});

    // TEB mínima em FS_BASE (o CRT/RenderWare usam fs:[0]=SEH e fs:[0x18]=self).
    {
        const fsb = recomp.lift_x86.FS_BASE;
        const tib: u32 = 0x0031_0000;
        // fs:[0x18] = TEB self; fs:[0]  = SEH chain (aponta p/ um nó em FS_BASE+0x100)
        std.mem.writeInt(u32, mem[fsb + 0x18 ..][0..4], tib, .little);
        std.mem.writeInt(u32, mem[fsb + 0x00 ..][0..4], fsb + 0x100, .little);
        std.mem.writeInt(u32, mem[fsb + 0x04 ..][0..4], 0xFFFF_FFFF, .little); // fim da SEH (-1)
        std.mem.writeInt(u32, mem[fsb + 0x2C ..][0..4], 0x0032_0000, .little); // TLS array
    }

    var lf = recomp.lift_x86.Lifter{ .code = code, .base_va = base };
    var cpu = recomp.interp.Cpu{ .eip = p.image_base + p.entry_point, .mem = .{ .buf = mem } };
    cpu.regs[4] = @intCast(IMAGE_SIZE - 0x1000); // pilha
    cpu.regs[5] = cpu.regs[4];

    // Pasta do jogo p/ os shims de arquivo (LEMON_GAME_DIR ou a pasta do exe).
    if (std.posix.getenv("LEMON_GAME_DIR")) |d| {
        runtime.shim_dispatch.setGameDir(d);
    } else if (std.fs.path.dirname(args[1])) |d| {
        runtime.shim_dispatch.setGameDir(d);
    }

    // Objetos COM-sombra para D3D8: deixam o jogo avançar pelo init gráfico e
    // registram a sequência REAL de chamadas D3D8 que o engine faz.
    var shadow = gfx.shadow.Shadow.init(a, mem);

    var hits: std.StringHashMapUnmanaged(u32) = .{};
    defer hits.deinit(a);
    var unimplemented: std.StringHashMapUnmanaged(void) = .{};
    defer unimplemented.deinit(a);

    std.debug.print("executando EntryPoint 0x{x:0>8} (max {d} passos)\n", .{ cpu.eip, max_steps });
    const dbg = std.posix.getenv("LEMON_DBG") != null;
    var ret_watch: u32 = 0;
    var steps: u64 = 0;
    var last_import: []const u8 = "";
    while (steps < max_steps) : (steps += 1) {
        if (dbg and cpu.eip == 0x0055b79b) {
            std.debug.print("--- GS FAIL @0x55b79b ecx=0x{x:0>8} cookie=0x{x:0>8} esp=0x{x:0>8} ebp=0x{x:0>8} ---\n", .{ cpu.regs[1], cpu.mem.rd32(0x611960), cpu.regs[4], cpu.regs[5] });
        }
        if (steps != 0 and steps % 500_000 == 0) {
            std.debug.print("  ... {d} passos, eip=0x{x:0>8}, imports={d}\n", .{ steps, cpu.eip, hits.count() });
        }
        // chamada de método D3D8 (ponteiro de vtable)? intercepta o thunk.
        if (gfx.shadow.Shadow.thunkOf(cpu.eip)) |t| {
            const r = shadow.dispatch(mem, cpu.regs[4], t.kind, t.method);
            if (dbg) std.debug.print("D3D8[{d}] {s}::{s} this=0x{x} ret=0x{x}\n", .{ steps, gfx.com.kindName(t.kind), gfx.com.methodName(t.kind, t.method), cpu.mem.rd32(cpu.regs[4] + 4), r.ret });
            if (dbg and (std.mem.eql(u8, gfx.com.methodName(t.kind, t.method), "SetRenderState") or std.mem.eql(u8, gfx.com.methodName(t.kind, t.method), "SetTextureStageState") or std.mem.eql(u8, gfx.com.methodName(t.kind, t.method), "CreateVertexBuffer") or std.mem.eql(u8, gfx.com.methodName(t.kind, t.method), "CreateIndexBuffer"))) {
                std.debug.print("    ARGS a0=0x{x} a1=0x{x} a2=0x{x} a3=0x{x}\n", .{ cpu.mem.rd32(cpu.regs[4] + 8), cpu.mem.rd32(cpu.regs[4] + 12), cpu.mem.rd32(cpu.regs[4] + 16), cpu.mem.rd32(cpu.regs[4] + 20) });
            }
            cpu.regs[0] = r.ret;
            const ret = cpu.mem.rd32(cpu.regs[4]);
            cpu.regs[4] +%= 4 + @as(u32, r.args) * 4;
            cpu.eip = ret;
            continue;
        }
        // chegou num stub de import?
        if (shimIndex(cpu.eip, imports.items.len)) |idx| {
            const imp = imports.items[idx];
            const name = imp.name.len > 0 and imp.name[0] != 0;
            var keybuf: [160]u8 = undefined;
            const key: []const u8 = if (name)
                (std.fmt.bufPrint(&keybuf, "{s}!{s}", .{ imp.dll, imp.name }) catch imp.name)
            else
                "<ordinal>";
            last_import = key;
            const res = runtime.shim_dispatch.call(key, &cpu);
            // Direct3DCreate8 → devolve um IDirect3D8 sombra (registra o pipeline).
            var res_ret = res.ret;
            if (std.mem.startsWith(u8, key, "d3d8.dll!Direct3DCreate8")) {
                const d3d = shadow.newObj(mem, .d3d8);
                res_ret = d3d;
                std.debug.print("*** Direct3DCreate8 → IDirect3D8-sombra @0x{x:0>8} ***\n", .{d3d});
            }
            const e = hits.getOrPut(a, a.dupe(u8, key) catch key) catch null;
            if (e) |entry_inner| {
                if (!entry_inner.found_existing) entry_inner.value_ptr.* = 0;
                entry_inner.value_ptr.* += 1;
            }
            if (!res.handled) {
                const kd = a.dupe(u8, key) catch key;
                if (unimplemented.get(key) == null) unimplemented.put(a, kd, {}) catch {};
            }
            if (trace) std.debug.print("IMP[{d}] {s} ret=0x{x}\n", .{ steps, key, res.ret });
            if (std.mem.startsWith(u8, key, "KERNEL32.dll!GetCommandLineA")) {
                std.debug.print("[dbg] GetCommandLineA ret=0x{x} str=\"{s}\"\n", .{ res.ret, std.mem.sliceTo(mem[res.ret..], 0) });
            }
            if (std.mem.startsWith(u8, key, "KERNEL32.dll!ExitProcess") or std.mem.startsWith(u8, key, "KERNEL32.dll!TerminateProcess")) {
                std.debug.print("--- STACK no momento do Exit/Terminate ---\n", .{});
                var si: u32 = 0;
                while (si < 32) : (si += 1) {
                    std.debug.print("  [esp+{d:>3}] = 0x{x:0>8}\n", .{ si * 4, cpu.mem.rd32(cpu.regs[4] + si * 4) });
                }
            }
            cpu.regs[0] = res_ret;
            // retorno stdcall: desempilha o endereço de retorno + limpa args (cdecl ok)
            if (cpu.regs[4] < IMAGE_SIZE - 4) {
                const ret = std.mem.readInt(u32, mem[cpu.regs[4]..][0..4], .little);
                cpu.regs[4] +%= 4 + @as(u32, res.args) * 4; // stdcall: callee limpa os args
                cpu.eip = ret;
            } else break;
            continue;
        }
        const rva = cpu.eip -% base;
        if (rva >= code.len) {
            std.debug.print("EIP fora do .text: 0x{x:0>8}\n", .{cpu.eip});
            if (dbg) {
                std.debug.print("--- CADEIA DE CHAMADAS (varredura da pilha) ---\n", .{});
                var si: u32 = 0;
                while (si < 96) : (si += 1) {
                    const v = cpu.mem.rd32(cpu.regs[4] + si * 4);
                    if (v >= 0x401000 and v < 0x5c8ba2) {
                        std.debug.print("  [esp+{d:>3}] = 0x{x:0>8}  <-- codigo\n", .{ si * 4, v });
                    }
                }
            }
            break;
        }
        if (shimIndex(cpu.eip, imports.items.len) == null and cpu.eip < p.image_base) {
            std.debug.print("EIP invalido: 0x{x:0>8}\n", .{cpu.eip});
            break;
        }
        var blk = recomp.ir.Block{ .guest_addr = cpu.eip };
        defer blk.deinit(a);
        const sz = lf.liftOne(a, &blk, rva) catch {
            std.debug.print("PAROU em 0x{x:0>8} (opcode 0x{x:0>2} não suportado)\n", .{ cpu.eip, code[rva] });
            break;
        };
        cpu.eip +%= @intCast(sz);
        const was_rva = rva;
        if (base +% @as(u32, @intCast(was_rva)) == 0x0055a0d2) {
            const m = blk.ops.items[0].call_ind.mem;
            std.debug.print("DEBUG call_ind: disp=0x{x} eff=0x{x} valor=0x{x}\n", .{ @as(u32, @bitCast(m.disp)), cpu.eff_addr_pub(m), cpu.mem.rd32(cpu.eff_addr_pub(m)) });
        }
        for (blk.ops.items) |op| cpu.exec(op);
        if (dbg and cpu.eip == 0x0055b0d4 and ret_watch == 0) {
            ret_watch = cpu.regs[4];
            std.debug.print("RETWATCH slot=0x{x:0>8} val=0x{x:0>8}\n", .{ ret_watch, cpu.mem.rd32(ret_watch) });
        }
        if (dbg and ret_watch != 0 and cpu.mem.rd32(ret_watch) != 0x004d7c45 and cpu.mem.rd32(ret_watch) != 0) {
            std.debug.print("RETWATCH mudou 0x{x:0>8}: 0x{x:0>8} (eip=0x{x:0>8})\n", .{ ret_watch, cpu.mem.rd32(ret_watch), cpu.eip });
            ret_watch = 0;
        }
    }

    std.debug.print("passos: {d} | imports chamados: {d} únicos\n", .{ steps, hits.count() });
    std.debug.print("heap_cur final: 0x{x:0>8}\n", .{runtime.shim_dispatch.heapTop()});
    if (shadow.pp_backbuffer_width != 0) {
        std.debug.print("=== CreateDevice REAL do jogo ===\n", .{});
        std.debug.print("  BackBuffer: {d}x{d} fmt=0x{x} count={d}\n", .{ shadow.pp_backbuffer_width, shadow.pp_backbuffer_height, shadow.pp_format, shadow.pp_backbuffer_count });
        std.debug.print("  SwapEffect={d} Windowed={d} AutoDepth={d} DepthFmt=0x{x}\n", .{ shadow.pp_swap_effect, shadow.pp_windowed, shadow.pp_auto_depth, shadow.pp_depth_format });
        std.debug.print("  Flags=0x{x} Refresh={d} Interval=0x{x}\n", .{ shadow.pp_flags, shadow.pp_refresh, shadow.pp_interval });
        std.debug.print("  Adapter={d} DevType={d} Behavior=0x{x}\n", .{ shadow.pp_adapter, shadow.pp_devtype, shadow.pp_behavior });
    }
    std.debug.print("EIP final: 0x{x:0>8} | EAX={x} ESP={x}\n", .{ cpu.eip, cpu.regs[0], cpu.regs[4] });
    std.debug.print("última import: {s}\n", .{last_import});
    std.debug.print("--- imports implementados (top) ---\n", .{});
    var it = hits.iterator();
    var n: usize = 0;
    while (it.next()) |e| : (n += 1) {
        if (n >= 25) break;
        std.debug.print("  {s} × {d}\n", .{ e.key_ptr.*, e.value_ptr.* });
    }
    std.debug.print("--- imports PENDENTES (não implementados) ---\n", .{});
    var it2 = unimplemented.keyIterator();
    var m: usize = 0;
    while (it2.next()) |k| : (m += 1) {
        if (m >= 25) break;
        std.debug.print("  {s}\n", .{k.*});
    }
    std.debug.print("pendentes: {d} de {d} vistos\n", .{ unimplemented.count(), hits.count() });
}
