//! runtime/kernel32.zig — shims de KERNEL32 usados pelo Madagascar.
//! A lista exata vem de docs/IMPORTS.md (107 funções em KERNEL32). Implementamos
//! por categoria; funções ainda não implementadas ficam registradas como stubs que
//! LOGAM a chamada (fallback do DECISIONS D9), para iterar a cobertura.
//!
//! Convenção: assinaturas com callconv(.C)/stdcall(x86)=.C em aarch64; argumentos
//! chegam no stack (fresh x86) — por ora tipamos 32-bit e deixamos o runtime cuidar.
const std = @import("std");
const core = @import("core");

/// Heap do guest: malloc/free reais do host, endereços de 32 bits.
pub const Heap = struct {
    alloc: std.mem.Allocator,

    pub fn heapAlloc(self: Heap, size: u32) ?u32 {
        const buf = self.alloc.alignedAlloc(u8, 8, size) catch return null;
        return @intCast(@intFromPtr(buf.ptr));
    }
    pub fn heapFree(self: Heap, ptr: u32) void {
        // free precisa saber o tamanho; o runtime real guarda um header. Placeholder.
        _ = self;
        _ = ptr;
    }
};

// ---- Tempo --------------------------------------------------------------
var freq: std.time.Timer = undefined;
var freq_init = false;

pub fn timeGetTime() callconv(.C) u32 {
    if (!freq_init) { freq = std.time.Timer.start() catch unreachable; freq_init = true; }
    return @truncate(freq.read() / std.time.ns_per_ms);
}

pub fn getTickCount() callconv(.C) u32 {
    return timeGetTime();
}

pub fn queryPerformanceCounter(out: ?*i64) callconv(.C) c_int {
    if (out) |p| p.* = @intCast(std.time.nanoTimestamp());
    return 1;
}
pub fn queryPerformanceFrequency(out: ?*i64) callconv(.C) c_int {
    if (out) |p| p.* = std.time.ns_per_s;
    return 1;
}

// ---- Arquivos (mapeia caminhos Windows → pasta do jogo) -----------------
// Representação simplificada: HANDLE = índice no array de OpenFile.
const OpenFile = struct { f: std.fs.File, path: []u8 };
var open_files: [64]?OpenFile = [_]?OpenFile{null} ** 64;
var open_guard: std.Thread.Mutex = .{};

fn allocHandle(of: OpenFile) ?u32 {
    open_guard.lock();
    defer open_guard.unlock();
    for (&open_files, 0..) |*slot, i| {
        if (slot.* == null) { slot.* = of; return @intCast(i + 1); }
    }
    return null;
}
pub fn handleToFile(h: u32) ?*std.fs.File {
    if (h == 0 or h > open_files.len) return null;
    if (open_files[h - 1]) |*of| return &of.f;
    return null;
}

/// Traduz um caminho Windows (`C:\...`, `.\LEVELS\...`) para a pasta do jogo.
pub fn translatePath(game_dir: []const u8, win_path: []const u8, buf: []u8) []const u8 {
    var tmp: [4096]u8 = undefined;
    var n: usize = 0;
    // remove prefixo de drive/unidade, converte '\' em '/'
    var i: usize = 0;
    if (win_path.len >= 3 and win_path[1] == ':' and (win_path[2] == '\\' or win_path[2] == '/')) i = 3;
    while (i < win_path.len and n + 1 < tmp.len) : (i += 1) {
        const c = win_path[i];
        if (c == '\\') {
            tmp[n] = '/';
        } else {
            tmp[n] = c;
        }
        n += 1;
    }
    return std.fmt.bufPrint(buf, "{s}/{s}", .{ game_dir, tmp[0..n] }) catch tmp[0..n];
}

pub fn createFileA(game_dir: []const u8, win_path: [*:0]const u8) ?u32 {
    var buf: [4096]u8 = undefined;
    const p = translatePath(game_dir, std.mem.span(win_path), &buf);
    const f = std.fs.cwd().openFile(p, .{ .mode = .read_write }) catch
        std.fs.cwd().openFile(p, .{ .mode = .read_only }) catch return null;
    return allocHandle(.{ .f = f, .path = std.fmt.allocPrint(std.heap.page_allocator, "{s}", .{p}) catch return null });
}

// ---- Sincronização (stubs reais mínimos) --------------------------------
pub fn initializeCriticalSection(ptr: ?*anyopaque) callconv(.C) void {
    if (ptr) |p| @as(*std.Thread.Mutex, @ptrCast(@alignCast(p))).* = .{};
}
pub fn enterCriticalSection(ptr: ?*anyopaque) callconv(.C) void {
    if (ptr) |p| @as(*std.Thread.Mutex, @ptrCast(@alignCast(p))).lock();
}
pub fn leaveCriticalSection(ptr: ?*anyopaque) callconv(.C) void {
    if (ptr) |p| @as(*std.Thread.Mutex, @ptrCast(@alignCast(p))).unlock();
}
pub fn deleteCriticalSection(ptr: ?*anyopaque) callconv(.C) void {
    _ = ptr;
}

pub fn outputDebugStringA(s: ?[*:0]const u8) callconv(.C) void {
    if (s) |p| core.log.info("[guest] {s}", .{std.mem.span(p)});
}

test "path translation" {
    var buf: [256]u8 = undefined;
    const r = translatePath("/game", "C:\\LEVELS\\GLOBAL.STREAM", &buf);
    try std.testing.expectEqualStrings("/game/LEVELS/GLOBAL.STREAM", r);
}
