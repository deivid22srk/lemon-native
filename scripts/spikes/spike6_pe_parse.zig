//! SPIKE/M2: roda o parser PE (ports/madagascar/recomp/pe.zig) sobre o Game.exe
//! real e imprime um resumo. Somente leitura.
//!   zig run scripts/spikes/spike6_pe_parse.zig -- <Game.exe>
const std = @import("std");
const recomp = @import("recomp");
const pe = recomp.pe;

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    const a = gpa.allocator();
    const args = try std.process.argsAlloc(a);
    defer std.process.argsFree(a, args);
    if (args.len < 2) { std.debug.print("uso: spike6 <Game.exe>\n", .{}); return error.Usage; }

    const data = try std.fs.cwd().readFileAlloc(a, args[1], 64 * 1024 * 1024);
    defer a.free(data);

    var p = try pe.Pe.parse(a, data);
    defer p.deinit();

    std.debug.print("PE32 i386 OK\n", .{});
    std.debug.print("  image_base = 0x{x:0>8}\n", .{p.image_base});
    std.debug.print("  entry(RVA) = 0x{x:0>8}  =>  VA 0x{x:0>8}\n", .{ p.entry_point, p.image_base + p.entry_point });
    std.debug.print("  sections   = {d}\n", .{p.num_sections});
    for (p.sections) |s| {
        std.debug.print("    {s: <10} RVA 0x{x:0>8} vsize 0x{x:0>6} raw {d}\n",
            .{ s.nameSlice(), s.virtual_address, s.virtual_size, s.size_of_raw_data });
    }
    std.debug.print("  import dir RVA = 0x{x:0>8}\n", .{p.importDirectoryRva()});
}
