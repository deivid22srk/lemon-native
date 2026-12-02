//! Cache de build incremental: cada estágio guarda o resultado indexado pela
//! entrada EXATA (hash da entrada + versão do estágio + versão da toolchain).
//! Se a chave bate, o estágio é pulado. Base das "fases que guardam o que já
//! foi feito" descritas no briefing (seção 3/6.6).
const std = @import("std");
const hash = @import("hash.zig");

pub const Cache = struct {
    alloc: std.mem.Allocator,
    dir: []const u8, // ex.: files/ports/<id>/build/cache

    pub fn init(alloc: std.mem.Allocator, dir: []const u8) Cache {
        return .{ .alloc = alloc, .dir = dir };
    }

    /// Chave = sha256(fase || toolchain || conteúdo/na de cada entrada).
    pub fn keyFor(self: *Cache, stage: []const u8, toolchain_version: []const u8, inputs: []const []const u8) ![64]u8 {
        _ = self;
        var h = std.crypto.hash.sha2.Sha256.init(.{});
        h.update(stage);
        h.update("|");
        h.update(toolchain_version);
        for (inputs) |in| {
            h.update("|");
            // Se `in` for um caminho existente, hasheia o conteúdo; senão, usa a
            // string como "entrada simbólica" (ex.: versão de config).
            if (std.fs.cwd().openFile(in, .{})) |f| {
                var file = f;
                defer file.close();
                var buf: [64 * 1024]u8 = undefined;
                while (true) {
                    const n = try file.read(&buf);
                    if (n == 0) break;
                    h.update(buf[0..n]);
                }
            } else |_| {
                h.update(in);
            }
        }
        var out: [32]u8 = undefined;
        h.final(&out);
        var hex: [64]u8 = undefined;
        hash.hexLower(&out, &hex);
        return hex;
    }

    /// Marca a fase como concluída para a chave dada.
    pub fn markDone(self: *Cache, key: [64]u8) !void {
        std.fs.cwd().makePath(self.dir) catch {};
        var buf: [512]u8 = undefined;
        const path = std.fmt.bufPrint(&buf, "{s}/{s}.done", .{ self.dir, key }) catch return error.PathTooLong;
        var f = try std.fs.cwd().createFile(path, .{});
        f.close();
    }

    /// Retorna true se a fase já foi concluída para a chave dada.
    pub fn isDone(self: *Cache, key: [64]u8) bool {
        var buf: [512]u8 = undefined;
        const path = std.fmt.bufPrint(&buf, "{s}/{s}.done", .{ self.dir, key }) catch return false;
        std.fs.cwd().access(path, .{}) catch return false;
        return true;
    }

    /// Executa `stage_fn` só se a chave ainda não foi concluída.
    pub fn runStage(self: *Cache, stage: []const u8, toolchain: []const u8, inputs: []const []const u8, ctx: anytype, stage_fn: anytype) !void {
        const key = try self.keyFor(stage, toolchain, inputs);
        if (self.isDone(key)) {
            std.debug.print("[cache] {s}: pulado (já feito)\n", .{stage});
            return;
        }
        std.debug.print("[cache] {s}: executando\n", .{stage});
        try stage_fn(ctx);
        try self.markDone(key);
    }
};

test "cache key is stable and content-sensitive" {
    const a = std.testing.allocator;
    var c = Cache.init(a, "/tmp/lemon-cache-test");
    const in1 = [_][]const u8{"symbolic-input-A"};
    const k1 = try c.keyFor("lift", "zig-0.13", &in1);
    const k2 = try c.keyFor("lift", "zig-0.13", &in1);
    try std.testing.expectEqualSlices(u8, &k1, &k2);
    const in2 = [_][]const u8{"symbolic-input-B"};
    const k3 = try c.keyFor("lift", "zig-0.13", &in2);
    try std.testing.expect(!std.mem.eql(u8, &k1, &k3));
}
