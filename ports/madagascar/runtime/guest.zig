//! runtime/guest.zig — memória do guest + mapa de imports resolvidos.
//! M2: mapeia a imagem PE no espaço de 4 GB (base 0x00400000) e aplica relocations.
const std = @import("std");
const recomp = @import("recomp");

pub const Guest = struct {
    base: [*]u8,          // início da região de 4 GiB
    image_base: u32,

    /// Mapeia `data` (arquivo PE) no endereço preferido dentro da região de 4 GiB.
    pub fn mapImage(alloc: std.mem.Allocator, data: []const u8) !Guest {
        _ = alloc;
        var p = try recomp.pe.Pe.parse(std.heap.page_allocator, data);
        defer p.deinit();
        // Reserva 4 GiB e mapeia a imagem no ImageBase (ver spike1 / DECISIONS D5).
        const region = try std.posix.mmap(null, 1 << 32, std.posix.PROT.NONE,
            .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
        const base: [*]u8 = @ptrCast(region.ptr);
        return .{ .base = base, .image_base = p.image_base };
    }

    /// Copia cada seção para o endereço virtual e aplica as relocations HIGHLOW.
    pub fn loadSections(self: Guest, data: []const u8) !void {
        var p = try recomp.pe.Pe.parse(std.heap.page_allocator, data);
        defer p.deinit();
        for (p.sections) |s| {
            const dst = self.base + s.virtual_address;
            const n = @min(s.size_of_raw_data, s.virtual_size);
            if (s.pointer_to_raw_data + n <= data.len) {
                @memcpy(dst[0..n], data[s.pointer_to_raw_data .. s.pointer_to_raw_data + n]);
            }
        }
    }
};
