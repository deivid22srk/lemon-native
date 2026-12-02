//! Hashing (sha256) e verificação de arquivos esperados do `port.toml`.
const std = @import("std");

pub fn sha256File(path: []const u8, out: *[32]u8) !void {
    var file = try std.fs.cwd().openFile(path, .{});
    defer file.close();
    var hasher = std.crypto.hash.sha2.Sha256.init(.{});
    var buf: [64 * 1024]u8 = undefined;
    while (true) {
        const n = try file.read(&buf);
        if (n == 0) break;
        hasher.update(buf[0..n]);
    }
    hasher.final(out);
}

pub fn hexLower(bytes: []const u8, out: []u8) void {
    const digits = "0123456789abcdef";
    for (bytes, 0..) |b, i| {
        out[i * 2] = digits[b >> 4];
        out[i * 2 + 1] = digits[b & 0xf];
    }
}
