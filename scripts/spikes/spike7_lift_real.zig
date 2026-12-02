//! SPIKE/M3: prova o pipeline PE → .text → lift → IR → emit_zig sobre o Game.exe
//! REAL do usuário, no entry point. Somente leitura.
//!   zig run --dep pe --dep lift --dep emit --dep ir \
//!     -Mroot=scripts/spikes/spike7_lift_real.zig \
//!     -Mpe=ports/madagascar/recomp/pe.zig \
//!     -Mlift=ports/madagascar/recomp/lift_x86.zig \
//!     -Memit=ports/madagascar/recomp/emit_zig.zig \
//!     -Mir=ports/madagascar/recomp/ir.zig -- <Game.exe>
const std = @import("std");
const recomp = @import("recomp");
const pe = recomp.pe;
const lift = recomp.lift_x86;
const emit = recomp.emit_zig;

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    const a = gpa.allocator();
    const args = try std.process.argsAlloc(a);
    defer std.process.argsFree(a, args);
    if (args.len < 2) return error.Usage;

    const data = try std.fs.cwd().readFileAlloc(a, args[1], 64 * 1024 * 1024);
    defer a.free(data);
    var p = try pe.Pe.parse(a, data);
    defer p.deinit();

    const text = p.find(".text") orelse return error.NoText;
    const base = p.image_base + text.virtual_address;
    const code = data[text.pointer_to_raw_data .. text.pointer_to_raw_data + text.size_of_raw_data];

    std.debug.print("=== lift no entry (RVA 0x{x:0>8}) ===\n", .{p.entry_point});
    var lf = lift.Lifter{ .code = code, .base_va = base };

    // RVA do entry relativo ao início de .text (não à image base).
    var rva = p.entry_point - text.virtual_address;
    var total_ops: usize = 0;
    var i: usize = 0;
    while (i < 8) : (i += 1) {
        const res = lf.liftBlock(a, rva, 24) catch |e| {
            std.debug.print("  bloco em 0x{x} parou: {}\n", .{ rva, e });
            break;
        };
        var b = res.block;
        defer b.deinit(a);
        std.debug.print("  bloco 0x{x:0>8}: {d} ops\n", .{ b.guest_addr, b.ops.items.len });
        total_ops += b.ops.items.len;
        if (b.ops.items.len == 0) break;
        // mostra a IR do primeiro bloco
        if (i == 0) {
            for (b.ops.items) |op| std.debug.print("    {any}\n", .{op});
        }
        rva = res.next_rva;
    }
    std.debug.print("total de ops levantadas: {d}\n", .{total_ops});

    // Emite Zig do primeiro bloco como prova do backend.
    const res0 = try lf.liftBlock(a, p.entry_point - text.virtual_address, 24);
    var b0 = res0.block;
    defer b0.deinit(a);
    var em = emit.Emitter.init();
    defer em.deinit(a);
    try em.emitBlock(a, &b0);
    std.debug.print("\n=== Zig emitido (backend emit_zig) ===\n{s}\n", .{em.source()});

    if (total_ops == 0) std.debug.print("AVISO: nenhuma op levantada (subconjunto do lifter).\n", .{});
}
