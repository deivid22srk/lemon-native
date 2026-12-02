//! runtime/imports.zig — tabela de despacho de imports Win32 (nome → stub host).
//! Descobrimos os imports reais no PORT.md; só implementamos o que o jogo usa.
//! Toda importação não implementada é LOGADA (nome + chamador) para virar pendência.
const std = @import("std");

pub const Shim = struct {
    dll: []const u8,
    name: []const u8,
    fn_ptr: *const anyopaque,
    implemented: bool,
};

pub const Table = struct {
    map: std.StringHashMapUnmanaged(Shim) = .{},

    pub fn init() Table { return .{}; }

    /// Registra um stub. `key` = "DLL!Func".
    pub fn add(self: *Table, a: std.mem.Allocator, dll: []const u8, name: []const u8,
               f: *const anyopaque, implemented: bool) !void {
        var buf: [128]u8 = undefined;
        const key = std.fmt.bufPrint(&buf, "{s}!{s}", .{ dll, name }) catch return error.NameTooLong;
        const owned = try a.dupe(u8, key);
        try self.map.put(a, owned, .{ .dll = dll, .name = name, .fn_ptr = f, .implemented = implemented });
    }

    pub fn deinit(self: *Table, a: std.mem.Allocator) void {
        var it = self.map.keyIterator();
        while (it.next()) |k| a.free(k.*);
        self.map.deinit(a);
    }

    /// Resolve por endereço IAT. Se não houver, loga (fallback do DECISIONS D9).
    pub fn resolve(self: *Table, key: []const u8) ?Shim {
        if (self.map.get(key)) |s| {
            if (!s.implemented) std.debug.print("[imports] NÃO IMPLEMENTADO: {s}\n", .{key});
            return s;
        }
        std.debug.print("[imports] faltando: {s}\n", .{key});
        return null;
    }
};
