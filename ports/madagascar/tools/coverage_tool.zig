//! ports/madagascar/tools/coverage_tool.zig — mede a cobertura do lifter no .text.
//!   zig build coverage -- <Game.exe> [max_bytes]
//! Varre o .text a partir do entry e conta: instruções levantadas, bytes cobertos
//! e o offset do opcode NÃO suportado mais frequente (guia para adicionar opcodes).
const std = @import("std");
const recomp = @import("recomp");

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    const a = gpa.allocator();
    const args = try std.process.argsAlloc(a);
    defer std.process.argsFree(a, args);
    if (args.len < 2) { std.debug.print("uso: coverage <Game.exe> [max_bytes]\n", .{}); return; }

    const data = try std.fs.cwd().readFileAlloc(a, args[1], 64 * 1024 * 1024);
    defer a.free(data);
    var p = try recomp.pe.Pe.parse(a, data);
    defer p.deinit();

    const text = p.find(".text") orelse return error.NoText;
    const base = p.image_base + text.virtual_address;
    const code = data[text.pointer_to_raw_data .. text.pointer_to_raw_data + text.size_of_raw_data];
    const max_bytes: usize = if (args.len >= 3) (std.fmt.parseInt(usize, args[2], 0) catch code.len) else code.len;

    var lf = recomp.lift_x86.Lifter{ .code = code, .base_va = base };
    const start: usize = p.entry_point - text.virtual_address;
    var off: usize = start;

    var lifted: usize = 0;
    var covered: usize = 0;
    var unsupported = std.AutoHashMap(u8, usize).init(a);
    defer unsupported.deinit();
    const end = @min(off + max_bytes, code.len);

    while (off < end and lifted < 5_000_000) {
        var tmp = recomp.ir.Block{ .guest_addr = 0 };
        defer tmp.deinit(a);
        const size = lf.liftOne(a, &tmp, off) catch |e| {
            if (e == error.Unsupported) {
                const op = code[off];
                const g = try unsupported.getOrPut(op);
                if (!g.found_existing) g.value_ptr.* = 0;
                g.value_ptr.* += 1;
                off += 1;
                continue;
            }
            break;
        };
        lifted += 1;
        covered += size;
        off += size;
    }

    const total = end - start;
    std.debug.print("=== cobertura do lifter (a partir do entry) ===\n", .{});
    std.debug.print("instruções levantadas : {d}\n", .{lifted});
    std.debug.print("bytes cobertos        : {d} / {d} ({d:.1}%)\n", .{ covered, total, 100.0 * @as(f64, @floatFromInt(covered)) / @as(f64, @floatFromInt(total)) });
    std.debug.print("opcodes não suportados: {d} (únicos: {d})\n", .{ total - covered, unsupported.count() });
    std.debug.print("\nopcodes que faltam (frequência):\n", .{});
    var it = unsupported.iterator();
    var list = std.ArrayList(OpCount).init(a);
    defer list.deinit();
    while (it.next()) |e| try list.append(.{ .op = e.key_ptr.*, .n = e.value_ptr.* });
    std.mem.sort(OpCount, list.items, {}, gtOp);
    for (list.items[0..@min(20, list.items.len)]) |e| {
        std.debug.print("  0x{x:0>2}  {d}×\n", .{ e.op, e.n });
    }
}

const OpCount = struct { op: u8, n: usize };
fn gtOp(_: void, x: OpCount, y: OpCount) bool {
    return x.n > y.n;
}
