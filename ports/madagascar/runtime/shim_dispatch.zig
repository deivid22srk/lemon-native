//! runtime/shim_dispatch.zig — liga os imports Win32 da IAT a implementações reais.
//! O interpretador cai num "stub" de import, chama este despachante e o shim lê os
//! argumentos da pilha do guest e devolve EAX. Funções ainda ausentes retornam 0 e
//! são registradas como pendência (fallback do DECISIONS D9).
//!
//! Convenção: KERNEL32/USER32 são **stdcall** — o callee desempilha os argumentos.
//! Por isso `Result.args` informa quantos argumentos o chamador deve descartar.
const std = @import("std");
const recomp = @import("recomp");
const core = @import("core");

const Cpu = recomp.interp.Cpu;

var t0: ?std.time.Timer = null;
var heap_cur: u32 = 0x0100_0000; // bump allocator (heap do guest)
var next_handle: u32 = 0x100;
var tls_next: u32 = 0;

fn arg(cpu: *Cpu, i: usize) u32 {
    return cpu.mem.rd32(cpu.regs[4] + 4 + @as(u32, @intCast(i * 4)));
}
fn wr(cpu: *Cpu, addr: u32, v: u32) void { cpu.mem.wr32(addr, v); }

pub const Result = struct { handled: bool, ret: u32 = 0, args: u8 = 0 };

/// Quantos argumentos (stdcall) cada função consome. Usado para ajustar ESP.
fn argCount(f: []const u8) u8 {
    const tbl = .{
        .{ "GetVersionExA", 1 }, .{ "GetModuleHandleA", 1 }, .{ "GetCommandLineA", 0 },
        .{ "GetStartupInfoA", 1 }, .{ "HeapCreate", 3 }, .{ "HeapAlloc", 3 }, .{ "HeapFree", 3 },
        .{ "HeapDestroy", 1 }, .{ "GetProcessHeap", 0 }, .{ "VirtualAlloc", 4 }, .{ "VirtualFree", 3 },
        .{ "TlsAlloc", 0 }, .{ "TlsFree", 1 }, .{ "TlsGetValue", 1 }, .{ "TlsSetValue", 2 },
        .{ "GetACP", 0 }, .{ "GetCPInfo", 2 }, .{ "GetLocaleInfoA", 3 }, .{ "GetStringTypeW", 4 },
        .{ "GetStringTypeA", 5 }, .{ "WideCharToMultiByte", 8 }, .{ "MultiByteToWideChar", 6 },
        .{ "CompareStringA", 6 }, .{ "CompareStringW", 6 }, .{ "GetEnvironmentStrings", 0 },
        .{ "GetEnvironmentStringsW", 0 }, .{ "FreeEnvironmentStringsA", 1 }, .{ "GetStdHandle", 1 },
        .{ "GetFileAttributesA", 1 }, .{ "CreateFileA", 7 }, .{ "ReadFile", 5 }, .{ "WriteFile", 5 },
        .{ "SetFilePointer", 4 }, .{ "GetFileSize", 2 }, .{ "GetFileType", 1 }, .{ "FlushFileBuffers", 1 },
        .{ "CloseHandle", 1 }, .{ "Sleep", 1 }, .{ "GetCurrentProcess", 0 }, .{ "GetCurrentThread", 0 },
        .{ "GetCurrentProcessId", 0 }, .{ "GetCurrentThreadId", 0 }, .{ "SetLastError", 1 }, .{ "GetLastError", 0 },
        .{ "OutputDebugStringA", 1 }, .{ "GetTickCount", 0 }, .{ "QueryPerformanceFrequency", 1 },
        .{ "QueryPerformanceCounter", 1 }, .{ "InitializeCriticalSection", 1 }, .{ "EnterCriticalSection", 1 },
        .{ "LeaveCriticalSection", 1 }, .{ "DeleteCriticalSection", 1 }, .{ "InterlockedIncrement", 1 },
        .{ "InterlockedDecrement", 1 }, .{ "InterlockedExchange", 2 }, .{ "SetHandleCount", 1 },
        .{ "IsProcessorFeaturePresent", 1 }, .{ "GetSystemDirectoryA", 2 }, .{ "GetCurrentDirectoryA", 2 },
        .{ "GetDiskFreeSpaceExA", 4 }, .{ "GetDriveTypeA", 1 }, .{ "GetLogicalDrives", 0 },
        .{ "timeGetTime", 0 }, .{ "timeBeginPeriod", 1 }, .{ "timeEndPeriod", 1 }, .{ "timeGetDevCaps", 2 },
        .{ "SetUnhandledExceptionFilter", 1 }, .{ "UnhandledExceptionFilter", 1 },
        .{ "GetExitCodeProcess", 2 }, .{ "GetModuleFileNameA", 3 }, .{ "GetModuleHandleW", 1 },
        .{ "LoadLibraryA", 1 }, .{ "GetProcAddress", 2 }, .{ "FreeLibrary", 1 },
        .{ "GetVersion", 0 }, .{ "GetSystemTime", 1 }, .{ "GetLocalTime", 1 }, .{ "SystemTimeToFileTime", 2 },
        .{ "LocalFileTimeToFileTime", 2 }, .{ "FileTimeToSystemTime", 2 },
        .{ "SetThreadPriority", 2 }, .{ "GetThreadPriority", 1 }, .{ "ResumeThread", 1 }, .{ "SuspendThread", 1 },
        .{ "CreateThread", 6 }, .{ "ExitThread", 1 }, .{ "GetExitCodeThread", 2 }, .{ "TerminateThread", 2 },
        .{ "WaitForSingleObject", 2 }, .{ "WaitForMultipleObjects", 5 }, .{ "CreateEventA", 4 },
        .{ "SetEvent", 1 }, .{ "ResetEvent", 1 }, .{ "CreateMutexA", 3 }, .{ "ReleaseMutex", 1 },
        .{ "CreateSemaphoreA", 4 }, .{ "ReleaseSemaphore", 3 }, .{ "GetSystemInfo", 1 },
        .{ "GetSystemDirectoryW", 2 }, .{ "FormatMessageA", 7 }, .{ "GetOEMCP", 0 },
        .{ "GlobalAlloc", 2 }, .{ "GlobalFree", 1 }, .{ "LocalAlloc", 2 }, .{ "LocalFree", 1 },
        .{ "GetStdHandle", 1 }, .{ "GetFileType", 1 }, .{ "GetEnvironmentStringsA", 0 },
        .{ "FreeEnvironmentStringsW", 1 }, .{ "GetFullPathNameA", 4 }, .{ "GetTempPathA", 2 },
        .{ "SetEndOfFile", 1 }, .{ "SetFileAttributesA", 2 }, .{ "DeleteFileA", 1 }, .{ "CreateDirectoryA", 2 },
        .{ "RemoveDirectoryA", 1 }, .{ "MoveFileA", 2 }, .{ "FindFirstFileA", 2 }, .{ "FindNextFileA", 2 },
        .{ "FindClose", 1 }, .{ "GetFileSizeEx", 2 }, .{ "SetFileTime", 4 }, .{ "GetFileTime", 4 },
        .{ "GetSystemTimeAsFileTime", 1 }, .{ "GetLocalTime", 1 }, .{ "GetDateFormatA", 6 }, .{ "GetTimeFormatA", 6 },
    };
    inline for (tbl) |e| {
        if (std.mem.eql(u8, f, e[0])) return e[1];
    }
    return 0;
}

pub fn call(name: []const u8, cpu: *Cpu) Result {
    const f = if (std.mem.indexOfScalar(u8, name, '!')) |i| name[i + 1 ..] else name;
    const args = argCount(f);

    if (eq(f, "GetTickCount") or eq(f, "timeGetTime")) return r(getTick(), args);
    if (eq(f, "GetCurrentProcessId") or eq(f, "GetCurrentThreadId")) return r(1, args);
    if (eq(f, "GetModuleHandleA") or eq(f, "GetModuleHandleW")) return r(0x00400000, args);
    if (eq(f, "GetCommandLineA") or eq(f, "GetCommandLineW")) return r(0x00400000, args); // pony: ptr válido
    if (eq(f, "GetProcessHeap")) return r(0x0050_0000, args);
    if (eq(f, "GetCurrentProcess") or eq(f, "GetCurrentThread")) return r(0xFFFF_FFFF, args);
    if (eq(f, "SetLastError") or eq(f, "SetHandleCount") or eq(f, "SetEvent") or eq(f, "ResetEvent") or
        eq(f, "ReleaseMutex") or eq(f, "InitializeCriticalSection") or eq(f, "EnterCriticalSection") or
        eq(f, "LeaveCriticalSection") or eq(f, "DeleteCriticalSection") or eq(f, "SetUnhandledExceptionFilter"))
        return r(0, args);
    if (eq(f, "GetLastError")) return r(0, args);
    if (eq(f, "GetACP") or eq(f, "GetOEMCP")) return r(1252, args); // Windows-1252
    if (eq(f, "IsProcessorFeaturePresent")) return r(1, args);
    if (eq(f, "GetVersion")) return r(0x05010004, args); // 5.1 build 4
    if (eq(f, "GetSystemDirectoryA") or eq(f, "GetSystemDirectoryW")) return copyStr(cpu, arg(cpu, 0), "C:\\WINDOWS\\SYSTEM32", args);
    if (eq(f, "GetCurrentDirectoryA") or eq(f, "GetCurrentDirectoryW")) return copyStr(cpu, arg(cpu, 1), ".", args);

    if (eq(f, "HeapCreate") or eq(f, "HeapDestroy")) return r(if (eq(f, "HeapCreate")) 0x0050_0000 else 1, args);
    if (eq(f, "HeapAlloc")) {
        const sz = arg(cpu, 2);
        const p = bump(sz);
        if (valid(cpu, p, sz)) @memset(cpu.mem.buf[p .. p + sz], 0);
        return r(p, args);
    }
    if (eq(f, "HeapFree") or eq(f, "GlobalFree") or eq(f, "LocalFree") or eq(f, "VirtualFree")) return r(1, args);
    if (eq(f, "VirtualAlloc") or eq(f, "GlobalAlloc") or eq(f, "LocalAlloc")) {
        const sz = if (eq(f, "VirtualAlloc")) arg(cpu, 1) else arg(cpu, 1);
        return r(bump(sz), args);
    }
    if (eq(f, "TlsAlloc")) { const h = tls_next; tls_next += 1; return r(h, args); }
    if (eq(f, "TlsFree")) return r(1, args);
    if (eq(f, "TlsGetValue")) return r(0, args);
    if (eq(f, "TlsSetValue")) return r(1, args);

    if (eq(f, "GetStartupInfoA")) { wr(cpu, arg(cpu, 0), 0); return r(0, args); }
    if (eq(f, "GetVersionExA")) {
        const p = arg(cpu, 0);
        if (valid(cpu, p, 20)) {
            const v = [_]u32{ 20, 5, 1, 2600, 2 };
            for (v, 0..) |x, i| wr(cpu, p + @as(u32, @intCast(i * 4)), x);
        }
        return r(1, args);
    }
    if (eq(f, "GetSystemInfo")) { const p = arg(cpu, 0); if (valid(cpu, p, 36)) @memset(cpu.mem.buf[p .. p + 36], 0); return r(0, args); }
    if (eq(f, "QueryPerformanceFrequency")) { const p = arg(cpu, 0); if (valid(cpu, p, 4)) wr(cpu, p, 1_000_000); return r(1, args); }
    if (eq(f, "QueryPerformanceCounter")) { const p = arg(cpu, 0); if (valid(cpu, p, 4)) wr(cpu, p, getTick()); return r(1, args); }

    if (eq(f, "OutputDebugStringA")) {
        const p = arg(cpu, 0);
        if (valid(cpu, p, 1)) {
            const s = std.mem.sliceTo(cpu.mem.buf[p..], 0);
            if (s.len > 0 and s.len < 512) core.log.info("[guest] {s}", .{s});
        }
        return r(0, args);
    }
    if (eq(f, "GetStringTypeW") or eq(f, "GetStringTypeA")) return r(1, args);
    if (eq(f, "GetCPInfo")) { wr(cpu, arg(cpu, 1), 0x0065); return r(1, args); }
    if (eq(f, "GetLocaleInfoA")) return copyStr(cpu, arg(cpu, 2), "C", args);
    if (eq(f, "CompareStringA") or eq(f, "CompareStringW")) return r(2, args); // CSTR_EQUAL
    if (eq(f, "WideCharToMultiByte") or eq(f, "MultiByteToWideChar")) return r(0, args);
    if (eq(f, "GetEnvironmentStrings") or eq(f, "GetEnvironmentStringsW")) return r(bump(4), args);

    if (eq(f, "GetStdHandle")) return r(0x0B, args); // pseudo-handle (stdout)
    if (eq(f, "GetFileType")) return r(2, args); // FILE_TYPE_CHAR
    if (eq(f, "LoadLibraryA") or eq(f, "GetModuleHandleW")) return r(0x00400000, args);
    if (eq(f, "GetProcAddress")) return r(0, args); // NULL: usa o fallback do CRT
    if (eq(f, "FreeLibrary")) return r(1, args);

    return .{ .handled = false, .ret = 0, .args = args };
}

fn eq(a: []const u8, b: []const u8) bool { return std.mem.eql(u8, a, b); }
fn r(v: u32, a: u8) Result { return .{ .handled = true, .ret = v, .args = a }; }
fn valid(cpu: *Cpu, p: u32, n: usize) bool { return p != 0 and @as(usize, p) + n <= cpu.mem.buf.len; }
fn bump(sz: u32) u32 {
    if (sz == 0 or sz > 0x0100_0000) return 0;
    const p = heap_cur;
    heap_cur += (sz + 15) & ~@as(u32, 15);
    return p;
}
fn copyStr(cpu: *Cpu, dst: u32, s: []const u8, a: u8) Result {
    if (valid(cpu, dst, s.len + 1)) {
        @memcpy(cpu.mem.buf[dst .. dst + s.len], s);
        cpu.mem.wr8(dst + @as(u32, @intCast(s.len)), 0);
    }
    return r(@intCast(s.len), a);
}
fn getTick() u32 {
    if (t0 == null) t0 = std.time.Timer.start() catch null;
    if (t0) |*t| return @truncate(t.read() / std.time.ns_per_ms);
    return 0;
}

test "shim: GetModuleHandleA devolve imagem; argCount correto" {
    const buf = try std.testing.allocator.alloc(u8, 0x10000);
    defer std.testing.allocator.free(buf);
    @memset(buf, 0);
    var cpu = Cpu{ .eip = 0, .mem = .{ .buf = buf } };
    const res = call("KERNEL32.dll!GetModuleHandleA", &cpu);
    try std.testing.expect(res.handled);
    try std.testing.expectEqual(@as(u32, 0x00400000), res.ret);
    try std.testing.expectEqual(@as(u8, 1), res.args);
}
