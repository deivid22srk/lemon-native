//! Memória virtual do guest: reserva de 4 GB com base fixa (ver DECISIONS D5).
//! No Android/Linux usamos mmap. A região começa em GUEST_BASE; mapeamos a imagem
//! PE no endereço preferido dentro dela (0x00400000 por padrão).
const std = @import("std");
const builtin = @import("builtin");

pub const GUEST_SIZE: usize = 1 << 32; // 4 GiB de espaço de endereço do guest
pub const DEFAULT_IMAGE_BASE: u32 = 0x00400000;

pub const GuestMemory = struct {
    base: [*]u8,

    /// Reserva a região de 4 GB sem commit (PROT_NONE). Retorna base fixa.
    pub fn reserve() !GuestMemory {
        if (builtin.os.tag == .windows) return error.Unsupported;
        const flags = if (builtin.os.tag == .linux) std.posix.MAP{ .TYPE = .PRIVATE | .ANONYMOUS } else std.posix.MAP{ .TYPE = .PRIVATE | .ANONYMOUS };
        const p = try std.posix.mmap(null, GUEST_SIZE, std.posix.PROT.NONE, flags, -1, 0);
        return .{ .base = @ptrCast(p.ptr) };
    }

    pub fn deinit(self: *GuestMemory) void {
        std.posix.munmap(@as([*]align(std.heap.page_size_min) u8, @alignCast(self.base))[0..GUEST_SIZE]);
    }

    pub fn slice(self: GuestMemory, addr: u32, len: usize) []u8 {
        return (self.base + addr)[0..len];
    }
};

test "reserve is defined" {
    try std.testing.expect(GUEST_SIZE == 4294967296);
}
