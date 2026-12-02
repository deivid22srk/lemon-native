//! recomp/pe.zig — carregador/analisador PE32 (x86) para o port Madagascar.
//! Somente leitura: NUNCA modifica o arquivo do usuário. Parser do M2.
const std = @import("std");

pub const DosHeader = extern struct {
    e_magic: u16,       // 'MZ'
    _pad1: [58]u8,
    e_lfanew: u32,      // offset do PE header
};

pub const CoffHeader = extern struct {
    Machine: u16,       // 0x14c = i386
    NumberOfSections: u16,
    TimeDateStamp: u32,
    PointerToSymbolTable: u32,
    NumberOfSymbols: u32,
    SizeOfOptionalHeader: u16,
    Characteristics: u16,
};

pub const Section = struct {
    name: [8]u8,
    virtual_size: u32,
    virtual_address: u32,
    size_of_raw_data: u32,
    pointer_to_raw_data: u32,
    characteristics: u32,

    pub fn nameSlice(self: *const Section) []const u8 {
        const end = std.mem.indexOfScalar(u8, &self.name, 0) orelse self.name.len;
        return self.name[0..end];
    }
};

pub const Pe = struct {
    data: []const u8,
    image_base: u32,
    entry_point: u32,       // RVA
    num_sections: u16,
    sections: []Section,
    alloc: std.mem.Allocator,

    pub fn parse(alloc: std.mem.Allocator, data: []const u8) !Pe {
        if (data.len < 0x40) return error.Truncated;
        if (std.mem.readInt(u16, data[0..2], .little) != 0x5A4D) return error.NotMz;
        const lfanew = std.mem.readInt(u32, data[0x3c..0x40], .little);
        if (lfanew + 4 + @sizeOf(CoffHeader) > data.len) return error.Truncated;
        if (std.mem.readInt(u32, data[lfanew..][0..4], .little) != 0x00004550) return error.NotPe;

        const coff_off = lfanew + 4;
        const machine = std.mem.readInt(u16, data[coff_off..][0..2], .little);
        if (machine != 0x014c) return error.NotI386;
        const nsec = std.mem.readInt(u16, data[coff_off + 2 ..][0..2], .little);
        const opt_size = std.mem.readInt(u16, data[coff_off + 16 ..][0..2], .little);

        const opt_off = coff_off + @sizeOf(CoffHeader);
        if (opt_off + opt_size > data.len) return error.Truncated;
        if (std.mem.readInt(u16, data[opt_off..][0..2], .little) != 0x10b) return error.NotPe32;
        const entry = std.mem.readInt(u32, data[opt_off + 16 ..][0..4], .little);
        const image_base = std.mem.readInt(u32, data[opt_off + 28 ..][0..4], .little);

        const sec_off = opt_off + opt_size;
        const sections = try alloc.alloc(Section, nsec);
        errdefer alloc.free(sections);
        for (0..nsec) |i| {
            const o = sec_off + i * 40;
            if (o + 40 > data.len) return error.Truncated;
            sections[i] = .{
                .name = data[o..][0..8].*,
                .virtual_size = std.mem.readInt(u32, data[o + 8 ..][0..4], .little),
                .virtual_address = std.mem.readInt(u32, data[o + 12 ..][0..4], .little),
                .size_of_raw_data = std.mem.readInt(u32, data[o + 16 ..][0..4], .little),
                .pointer_to_raw_data = std.mem.readInt(u32, data[o + 20 ..][0..4], .little),
                .characteristics = std.mem.readInt(u32, data[o + 36 ..][0..4], .little),
            };
        }
        return .{ .data = data, .image_base = image_base, .entry_point = entry,
                  .num_sections = nsec, .sections = sections, .alloc = alloc };
    }

    pub fn deinit(self: *Pe) void { self.alloc.free(self.sections); }

    pub fn find(self: *const Pe, name: []const u8) ?*const Section {
        for (self.sections) |*s| if (std.mem.eql(u8, s.nameSlice(), name)) return s;
        return null;
    }

    /// Lê o array de import descriptors (RVA) do data directory [1].
    pub fn importDirectoryRva(self: *const Pe) u32 {
        const lfanew = std.mem.readInt(u32, self.data[0x3c..0x40], .little);
        const opt_off = lfanew + 4 + @sizeOf(CoffHeader);
        const dd_off = opt_off + 96; // DataDirectory do PE32 opcional
        return std.mem.readInt(u32, self.data[dd_off + 8 ..][0..4], .little); // [1] Import
    }

    /// Converte um RVA para offset no arquivo usando a tabela de seções.
    pub fn rvaToOffset(self: *const Pe, rva: u32) ?usize {
        for (self.sections) |s| {
            if (rva >= s.virtual_address and rva < s.virtual_address + @max(s.virtual_size, s.size_of_raw_data)) {
                return s.pointer_to_raw_data + (rva - s.virtual_address);
            }
        }
        // Se o RVA cai dentro dos headers (r < tamanho dos headers), é offset direto.
        if (rva < self.sections[0].pointer_to_raw_data) return rva;
        return null;
    }

    fn readCStr(self: *const Pe, off: usize) []const u8 {
        if (off >= self.data.len) return "";
        const end = std.mem.indexOfScalarPos(u8, self.data, off, 0) orelse self.data.len;
        return self.data[off..end];
    }

    pub const ImportedFunc = struct { dll: []const u8, name: []const u8, ordinal: ?u16, iat_rva: u32 };
    pub const ImportVisitor = *const fn (ctx: ?*anyopaque, f: ImportedFunc) void;

    /// Percorre os import descriptors e chama `visit` para cada função importada.
    pub fn parseImports(self: *const Pe, ctx: ?*anyopaque, visit: ImportVisitor) void {
        const desc_rva = self.importDirectoryRva();
        if (desc_rva == 0) return;
        var off = self.rvaToOffset(desc_rva) orelse return;
        // ImageImportDescriptor: 5 DWORDs (20 bytes). Termina com descriptor zerado.
        while (off + 20 <= self.data.len) {
            const orig_first_thunk = std.mem.readInt(u32, self.data[off..][0..4], .little);
            const name_rva = std.mem.readInt(u32, self.data[off + 12 ..][0..4], .little);
            const first_thunk = std.mem.readInt(u32, self.data[off + 16 ..][0..4], .little);
            if (orig_first_thunk == 0 and name_rva == 0 and first_thunk == 0) break;

            const dll_off = self.rvaToOffset(name_rva) orelse break;
            const dll = self.readCStr(dll_off);

            const thunk_rva = if (orig_first_thunk != 0) orig_first_thunk else first_thunk;
            var t_off = self.rvaToOffset(thunk_rva) orelse break;
            var iat = first_thunk;
            while (t_off + 4 <= self.data.len) {
                const thunk = std.mem.readInt(u32, self.data[t_off..][0..4], .little);
                if (thunk == 0) break;
                if (thunk & 0x8000_0000 != 0) {
                    visit(ctx, .{ .dll = dll, .name = "", .ordinal = @intCast(thunk & 0xffff), .iat_rva = iat });
                } else {
                    const hint_off = self.rvaToOffset(thunk) orelse break;
                    const nm = self.readCStr(hint_off + 2); // pula o HINT (u16)
                    visit(ctx, .{ .dll = dll, .name = nm, .ordinal = null, .iat_rva = iat });
                }
                t_off += 4;
                iat += 4;
            }
            off += 20;
        }
    }
};

test "parse rejects non-MZ" {
    try std.testing.expectError(error.NotMz, Pe.parse(std.testing.allocator, &[_]u8{0} ** 0x40));
}
