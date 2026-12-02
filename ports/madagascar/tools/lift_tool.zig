//! ports/madagascar/tools/lift_tool.zig — CLI de dev.
//!   zig build lift -- <Game.exe>
//! Levanta o entry point (PE→IR) e imprime a IR + o Zig emitido. Somente leitura.
const std = @import("std");
const recomp = @import("recomp");

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    const a = gpa.allocator();
    const args = try std.process.argsAlloc(a);
    defer std.process.argsFree(a, args);
    if (args.len < 2) {
        std.debug.print("uso: lift <Game.exe>\n", .{});
        return;
    }
    const data = try std.fs.cwd().readFileAlloc(a, args[1], 64 * 1024 * 1024);
    defer a.free(data);
    var p = try recomp.pe.Pe.parse(a, data);
    defer p.deinit();

    const text = p.find(".text") orelse return error.NoText;
    const base = p.image_base + text.virtual_address; // VA de code[0]
    const code = data[text.pointer_to_raw_data .. text.pointer_to_raw_data + text.size_of_raw_data];

    std.debug.print("entry VA = 0x{x:0>8}\n", .{p.image_base + p.entry_point});
    var lf = recomp.lift_x86.Lifter{ .code = code, .base_va = base };
    // RVA do entry relativo ao INÍCIO de .text (não à image base).
    var rva = p.entry_point - text.virtual_address;
    var i: usize = 0;
    while (i < 6) : (i += 1) {
        const res = lf.liftBlock(a, rva, 24) catch |e| {
            std.debug.print("  parou em 0x{x}: {}\n", .{ rva, e });
            break;
        };
        var b = res.block;
        defer b.deinit(a);
        std.debug.print("bloco 0x{x:0>8}: {d} ops\n", .{ b.guest_addr, b.ops.items.len });
        if (b.ops.items.len == 0) break;
        rva = res.next_rva;
    }

    const res0 = try lf.liftBlock(a, p.entry_point - text.virtual_address, 24);
    var b0 = res0.block;
    defer b0.deinit(a);
    var em = recomp.emit_zig.Emitter.init();
    defer em.deinit(a);
    try em.emitBlock(a, &b0);
    std.debug.print("\n{s}", .{em.source()});
}
