//! ports/madagascar/tools/imports_tool.zig — lista os imports do Game.exe.
//!   zig build imports -- <Game.exe>
//! Gera a lista de shims que o runtime precisa implementar (entrada do M2).
const std = @import("std");
const recomp = @import("recomp");

var counts: std.StringHashMapUnmanaged(u32) = .{};

fn onImport(ctx: ?*anyopaque, f: recomp.pe.Pe.ImportedFunc) void {
    const a: std.mem.Allocator = @as(*const std.mem.Allocator, @ptrCast(@alignCast(ctx.?))).*;
    const e = counts.getOrPut(a, f.dll) catch return;
    if (!e.found_existing) e.value_ptr.* = 0;
    e.value_ptr.* += 1;
    if (f.ordinal) |o| {
        std.debug.print("  {s: <14} #{d}\n", .{ f.dll, o });
    } else {
        std.debug.print("  {s: <14} {s}\n", .{ f.dll, f.name });
    }
}

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    const a = gpa.allocator();
    const args = try std.process.argsAlloc(a);
    defer std.process.argsFree(a, args);
    if (args.len < 2) { std.debug.print("uso: imports <Game.exe>\n", .{}); return; }

    const data = try std.fs.cwd().readFileAlloc(a, args[1], 64 * 1024 * 1024);
    defer a.free(data);
    var p = try recomp.pe.Pe.parse(a, data);
    defer p.deinit();

    std.debug.print("=== imports de {s} ===\n", .{args[1]});
    var alloc_ptr = a;
    p.parseImports(@ptrCast(&alloc_ptr), onImport);

    std.debug.print("\n=== resumo por DLL ===\n", .{});
    var it = counts.iterator();
    while (it.next()) |e| std.debug.print("  {s: <14} {d} funções\n", .{ e.key_ptr.*, e.value_ptr.* });
}
