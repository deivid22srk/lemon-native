//! Zip (para "compartilhar log de build"). Implementação mínima no core.
//! Placeholder: empacota entradas em .zip (store). Implementação completa no M1.
const std = @import("std");

pub const Entry = struct { name: []const u8, data: []const u8 };

pub const Zip = struct {
    entries: std.ArrayListUnmanaged(Entry) = .{},

    pub fn init() Zip {
        return .{};
    }
    pub fn add(self: *Zip, alloc: std.mem.Allocator, name: []const u8, data: []const u8) !void {
        try self.entries.append(alloc, .{ .name = name, .data = data });
    }
    pub fn deinit(self: *Zip, alloc: std.mem.Allocator) void {
        self.entries.deinit(alloc);
    }
};
