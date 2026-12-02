//! Logging com níveis. Saída para arquivo (files/ports/<id>/logs) e stderr.
const std = @import("std");

pub const Level = enum { debug, info, warn, err };

pub var min_level: Level = .info;

pub fn log(level: Level, comptime fmt: []const u8, args: anytype) void {
    if (@intFromEnum(level) < @intFromEnum(min_level)) return;
    const tag = switch (level) {
        .debug => "DEBUG",
        .info => "INFO ",
        .warn => "WARN ",
        .err => "ERROR",
    };
    std.debug.print("[{s}] " ++ fmt ++ "\n", .{tag} ++ args);
}

pub fn info(comptime fmt: []const u8, args: anytype) void {
    log(.info, fmt, args);
}
pub fn warn(comptime fmt: []const u8, args: anytype) void {
    log(.warn, fmt, args);
}
pub fn err(comptime fmt: []const u8, args: anytype) void {
    log(.err, fmt, args);
}
