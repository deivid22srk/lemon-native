//! SPIKE 6.7-1: reservar região de 4 GB com base fixa e mapear a imagem "PE"
//! no endereço preferido (0x00400000) DENTRO da região. Mede o que o SO permite.
//! Compilar/rodar: zig run scripts/spikes/spike1_reserve4g.zig
const std = @import("std");

const GUEST_SIZE: usize = 1 << 32; // 4 GiB
const IMAGE_BASE: usize = 0x00400000; // endereço preferido do PE

pub fn main() !void {
    var t = std.time.Timer.start() catch unreachable;

    // 1) Reservar 4 GB de espaço de endereço (sem commit).
    const region = std.posix.mmap(
        null,
        GUEST_SIZE,
        std.posix.PROT.NONE,
        .{ .TYPE = .PRIVATE, .ANONYMOUS = true },
        -1,
        0,
    ) catch |e| {
        std.debug.print("FAIL reserve 4GiB: {}\n", .{e});
        return;
    };
    const base = @intFromPtr(region.ptr);
    std.debug.print("PASS reserve 4GiB at 0x{x} in {d} ms\n", .{ base, t.read() / 1_000_000 });

    // 2) Mapear 8 MiB executável/gravável na IMAGE_BASE dentro da região reservada.
    //    (No runtime real, mapeia-se o PE aqui; PROT_NONE é dividido em RWX->RX.)
    const off = IMAGE_BASE; // offset dentro da região
    const img = std.posix.mmap(
        @ptrFromInt(base + off),
        8 * 1024 * 1024,
        std.posix.PROT.READ | std.posix.PROT.WRITE | std.posix.PROT.EXEC,
        .{ .TYPE = .PRIVATE, .ANONYMOUS = true, .FIXED = true },
        -1,
        0,
    ) catch |e| {
        std.debug.print("FAIL fixed map at 0x{x}: {}\n", .{ IMAGE_BASE, e });
        return;
    };
    std.debug.print("PASS fixed RWX map at 0x{x}\n", .{@intFromPtr(img.ptr)});

    // 3) Escrever e executar uma função ARM64/x86? Aqui (x86_64) escrevemos um
    //    'ret' e chamamos, só para provar que memória anônima é executável.
    //    Em aarch64 o ret é 0xD65F03C0 (little-endian: C0 03 5F D6).
    const code: []const u8 = if (@import("builtin").cpu.arch == .aarch64)
        &[_]u8{ 0xC0, 0x03, 0x5F, 0xD6 } // ret
    else
        &[_]u8{0xC3}; // x86_64: ret
    @memcpy(img[0..code.len], code);
    const f: *const fn () callconv(.C) void = @ptrCast(@alignCast(img.ptr));
    f();
    std.debug.print("PASS executed generated code (RWX anonymous) at fixed base\n", .{});

    // 4) mprotect RWX -> RX (padrão W^X para Android: nunca deixar RWX).
    const page = std.mem.page_size;
    const aligned_len = std.mem.alignForward(usize, code.len, page);
    std.posix.mprotect(img[0..aligned_len], std.posix.PROT.READ | std.posix.PROT.EXEC) catch |e| {
        std.debug.print("FAIL mprotect RX: {}\n", .{e});
        return;
    };
    f();
    std.debug.print("PASS mprotect RWX->RX + execute\n", .{});

    std.debug.print("SPIKE1: ALL PASS\n", .{});
}
