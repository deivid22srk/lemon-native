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
var cmdline_a: u32 = 0;
var cmdline_w: u32 = 0;

// ---- Arquivos reais mapeados p/ a pasta do jogo (LEMON_GAME_DIR) ----
const OpenFile = struct { file: std.fs.File, size: u64, pos: u64 };
var open_files: [64]?OpenFile = [_]?OpenFile{null} ** 64;
var game_dir_buf: [1024]u8 = undefined;
var game_dir: []const u8 = "";

pub fn setGameDir(dir: []const u8) void {
    const n = @min(dir.len, game_dir_buf.len);
    @memcpy(game_dir_buf[0..n], dir[0..n]);
    game_dir = game_dir_buf[0..n];
}

fn translateWinPath(win: []const u8, buf: []u8) []const u8 {
    var tmp: [4096]u8 = undefined;
    var n: usize = 0;
    var i: usize = 0;
    if (win.len >= 3 and win[1] == ':' and (win[2] == '\\' or win[2] == '/')) i = 3;
    while (i < win.len and n + 1 < tmp.len) : (i += 1) tmp[n] = if (win[i] == '\\') '/' else win[i];
    n = @min(n, tmp.len);
    return std.fmt.bufPrint(buf, "{s}/{s}", .{ game_dir, tmp[0..n] }) catch tmp[0..n];
}

fn allocFileHandle(of: OpenFile) u32 {
    var i: usize = 0;
    while (i < open_files.len) : (i += 1) {
        if (open_files[i] == null) { open_files[i] = of; return @intCast(i + 1 + 0x400); }
    }
    return 0; // INVALID_HANDLE_VALUE
}
fn getFileHandle(h: u32) ?*OpenFile {
    if (h < 0x401 or h > 0x400 + open_files.len) return null;
    if (open_files[h - 0x401]) |*of| return of;
    return null;
}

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
        .{ "HeapSize", 3 }, .{ "HeapReAlloc", 4 },
        .{ "SystemParametersInfoA", 4 }, .{ "SystemParametersInfoW", 4 },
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
        .{ "RegOpenKeyA", 3 }, .{ "RegOpenKeyExA", 5 }, .{ "RegCreateKeyA", 3 }, .{ "RegCreateKeyExA", 9 },
        .{ "RegCloseKey", 1 }, .{ "RegQueryValueExA", 6 }, .{ "RegQueryValueExW", 6 }, .{ "RegSetValueExA", 6 },
        .{ "RegDeleteKeyA", 2 }, .{ "RegDeleteValueA", 2 }, .{ "RegEnumKeyA", 4 }, .{ "RegEnumValueA", 8 },
        .{ "CoInitialize", 1 }, .{ "CoUninitialize", 0 }, .{ "CoCreateInstance", 5 },
        .{ "CoTaskMemAlloc", 1 }, .{ "CoTaskMemFree", 1 },
        // USER32 (a maior parte usada pelo loop de mensagens/janela do jogo)
        .{ "AdjustWindowRect", 3 }, .{ "AdjustWindowRectEx", 4 }, .{ "CharUpperA", 1 },
        .{ "ClientToScreen", 2 }, .{ "CreateWindowExA", 12 }, .{ "DefWindowProcA", 4 },
        .{ "DestroyWindow", 1 }, .{ "DispatchMessageA", 1 }, .{ "EnumDisplaySettingsA", 3 },
        .{ "GetClientRect", 2 }, .{ "GetCursorPos", 1 }, .{ "GetForegroundWindow", 0 },
        .{ "GetMenu", 1 }, .{ "GetSystemMetrics", 1 }, .{ "GetWindowLongA", 2 },
        .{ "GetDesktopWindow", 0 }, .{ "LoadCursorA", 2 }, .{ "LoadCursorW", 2 },
        .{ "LoadCursorFromFileA", 1 }, .{ "ScreenToClient", 2 }, .{ "ReleaseCapture", 0 },
        .{ "CharLowerA", 1 }, .{ "CharLowerW", 1 }, .{ "GetMessageA", 4 }, .{ "GetMessageW", 4 },
        .{ "CreateWindowExW", 12 }, .{ "RegisterClassExW", 1 }, .{ "DefWindowProcW", 4 },
        .{ "DestroyWindow", 1 }, .{ "TranslateMessage", 1 }, .{ "GetClientRect", 2 },
        .{ "GetWindowRect", 2 }, .{ "InvalidateRect", 3 }, .{ "IsIconic", 1 },
        .{ "LoadIconA", 2 }, .{ "MapVirtualKeyA", 2 }, .{ "MessageBoxA", 4 },
        .{ "PeekMessageA", 5 }, .{ "PostQuitMessage", 1 }, .{ "PtInRect", 3 },
        .{ "RegisterClassExA", 1 }, .{ "SendMessageA", 4 }, .{ "SetCapture", 1 },
        .{ "SetCursorPos", 2 }, .{ "SetWindowLongA", 3 }, .{ "SetWindowPos", 7 },
        .{ "ShowCursor", 1 }, .{ "ShowWindow", 2 }, .{ "TranslateMessage", 1 },
        .{ "UpdateWindow", 1 }, .{ "ValidateRect", 2 }, .{ "wsprintfW", 0 }, .{ "wsprintfA", 0 },
        // KERNEL32 restantes
        .{ "CancelIo", 1 }, .{ "ChangeDisplaySettingsA", 2 }, .{ "CreateFileMappingA", 6 },
        .{ "CreateFileW", 7 }, .{ "GetFileAttributesExA", 3 }, .{ "GetOverlappedResult", 4 },
        .{ "MapViewOfFile", 5 }, .{ "UnmapViewOfFile", 1 },
        .{ "GetTimeZoneInformation", 1 }, .{ "IsBadCodePtr", 1 }, .{ "IsBadReadPtr", 2 },
        .{ "IsBadWritePtr", 2 }, .{ "ReadFileEx", 5 }, .{ "SetEnvironmentVariableA", 2 },
        .{ "SetStdHandle", 2 }, .{ "VirtualProtect", 4 }, .{ "VirtualQuery", 3 },
        .{ "RaiseException", 4 }, .{ "RtlUnwind", 4 }, .{ "TerminateProcess", 2 },
        .{ "ExitProcess", 1 }, .{ "LCMapStringA", 6 }, .{ "LCMapStringW", 6 },
        // binkw32 (stdcall) e d3d8
        .{ "_BinkOpen", 2 }, .{ "_BinkClose", 1 }, .{ "_BinkDoFrame", 1 }, .{ "_BinkNextFrame", 1 },
        .{ "_BinkWait", 1 }, .{ "_BinkCopyToBuffer", 9 }, .{ "_BinkOpenDirectSound", 1 },
        .{ "_BinkSetSoundSystem", 2 }, .{ "Direct3DCreate8", 1 },
        .{ "SystemParametersInfoA", 4 }, .{ "SystemParametersInfoW", 4 },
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
    if (eq(f, "timeBeginPeriod") or eq(f, "timeEndPeriod")) return r(0, args); // TIMERR_NOERROR
    if (eq(f, "timeGetDevCaps")) {
        const p = arg(cpu, 0);
        if (valid(cpu, p, 8)) { wr(cpu, p, 1); wr(cpu, p + 4, 1000); } // wPeriodMin/Max
        return r(0, args);
    }    if (eq(f, "GetCurrentProcessId") or eq(f, "GetCurrentThreadId")) return r(1, args);
    if (eq(f, "GetModuleHandleA") or eq(f, "GetModuleHandleW")) return r(0x00400000, args);
    if (eq(f, "GetCommandLineA")) {
        // O CRT parseia argv a partir desta string; devolver o início da imagem
        // (0x00400000 = "MZ...") fazia o parser falhar com exit(9). Fornecemos
        // uma linha de comando real "C:\GAME\GAME.EXE" (NUL-terminada).
        if (cmdline_a == 0) {
            const s = "C:\\GAME\\GAME.EXE";
            const p = bump(@intCast(s.len + 1));
            if (valid(cpu, p, s.len + 1)) {
                @memcpy(cpu.mem.buf[p .. p + s.len], s);
                cpu.mem.wr8(p + @as(u32, @intCast(s.len)), 0);
            }
            cmdline_a = p;
        }
        return r(cmdline_a, args);
    }
    if (eq(f, "GetCommandLineW")) {
        if (cmdline_w == 0) {
            const s = "C:\\GAME\\GAME.EXE";
            const p = bump(@intCast((s.len + 1) * 2));
            if (valid(cpu, p, (s.len + 1) * 2)) {
                var i: usize = 0;
                while (i < s.len) : (i += 1) {
                    cpu.mem.wr8(p + @as(u32, @intCast(i * 2)), s[i]);
                    cpu.mem.wr8(p + @as(u32, @intCast(i * 2 + 1)), 0);
                }
                cpu.mem.wr8(p + @as(u32, @intCast(s.len * 2)), 0);
                cpu.mem.wr8(p + @as(u32, @intCast(s.len * 2 + 1)), 0);
            }
            cmdline_w = p;
        }
        return r(cmdline_w, args);
    }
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
    if (eq(f, "HeapSize")) return r(0x40, args); // tamanho aproximado (bump alloc não guarda size)
    if (eq(f, "HeapReAlloc")) {
        // Sem realocação real (bump): aloca novo bloco e copia o solicitado.
        const old = arg(cpu, 2);
        const sz = arg(cpu, 3);
        const p = bump(sz);
        if (valid(cpu, p, sz) and valid(cpu, old, sz)) @memcpy(cpu.mem.buf[p .. p + sz], cpu.mem.buf[old .. old + sz]);
        return r(p, args);
    }
    if (eq(f, "InterlockedIncrement")) {
        const p = arg(cpu, 0);
        const v = cpu.mem.rd32(p) +% 1;
        cpu.mem.wr32(p, v);
        return r(v, args);
    }
    if (eq(f, "InterlockedDecrement")) {
        const p = arg(cpu, 0);
        const v = cpu.mem.rd32(p) -% 1;
        cpu.mem.wr32(p, v);
        return r(v, args);
    }
    if (eq(f, "InterlockedExchange")) {
        const p = arg(cpu, 0);
        const nv = arg(cpu, 1);
        const ov = cpu.mem.rd32(p);
        cpu.mem.wr32(p, nv);
        return r(ov, args);
    }
    if (eq(f, "CreateMutexA")) { const h = next_handle; next_handle += 1; return r(h, args); }
    if (eq(f, "CreateThread")) { const h = next_handle; next_handle += 1; return r(h, args); }
    if (eq(f, "ResumeThread") or eq(f, "SuspendThread")) return r(0, args);
    if (eq(f, "ExitThread") or eq(f, "TerminateThread")) return r(0, args);
    if (eq(f, "CreateSemaphoreA")) { const h = next_handle; next_handle += 1; return r(h, args); }
    if (eq(f, "ReleaseSemaphore") or eq(f, "WaitForSingleObject") or eq(f, "WaitForMultipleObjects")) return r(0, args);
    if (eq(f, "CreateEventA")) { const h = next_handle; next_handle += 1; return r(h, args); }
    if (eq(f, "GetSystemTimeAsFileTime")) {
        // FILETIME (100ns desde 1601). Aproximação monotônica.
        const p = arg(cpu, 0);
        if (valid(cpu, p, 8)) {
            wr(cpu, p, 0);
            wr(cpu, p + 4, 0x01D0_0000); // valor plausível
        }
        return r(0, args);
    }
    if (eq(f, "SystemParametersInfoA") or eq(f, "SystemParametersInfoW")) {
        // UI do init gráfico: devolve sucesso; se houver buffer de saída, zera-o.
        const pv = arg(cpu, 2);
        const sz = arg(cpu, 3);
        if (pv != 0 and sz > 0 and sz < 0x1000 and valid(cpu, pv, sz)) @memset(cpu.mem.buf[pv .. pv + sz], 0);
        return r(1, args);
    }
    if (eq(f, "VirtualAlloc") or eq(f, "GlobalAlloc") or eq(f, "LocalAlloc")) {
        const sz = if (eq(f, "VirtualAlloc")) arg(cpu, 1) else arg(cpu, 1);
        return r(bump(sz), args);
    }
    if (eq(f, "TlsAlloc")) { const h = tls_next; tls_next += 1; return r(h, args); }
    if (eq(f, "TlsFree")) return r(1, args);
    if (eq(f, "TlsGetValue")) return r(0, args);
    if (eq(f, "TlsSetValue")) return r(1, args);

    if (eq(f, "GetStartupInfoA")) {
        // STARTUPINFOA tem 68 bytes; o CRT lê cb, dwFlags e (se STARTF_USESTDHANDLES)
        // os handles. Zerar tudo e preencher cb=68.
        const p = arg(cpu, 0);
        if (valid(cpu, p, 68)) {
            @memset(cpu.mem.buf[p .. p + 68], 0);
            wr(cpu, p, 68);
        }
        return r(0, args);
    }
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
    // ---- Arquivos reais (pasta do jogo em LEMON_GAME_DIR) ----
    if (eq(f, "CreateFileA") or eq(f, "CreateFileW")) {
        const np = arg(cpu, 0);
        if (!valid(cpu, np, 1) or game_dir.len == 0) return r(0xFFFF_FFFF, args); // INVALID_HANDLE_VALUE
        const win = std.mem.sliceTo(cpu.mem.buf[np..], 0);
        var pbuf: [4200]u8 = undefined;
        const p = translateWinPath(win, &pbuf);
        const fh = std.fs.cwd().openFile(p, .{ .mode = .read_only }) catch {
            std.debug.print("[file] CreateFileA MISS \"{s}\"\n", .{win});
            return r(0xFFFF_FFFF, args);
        };
        const sz = (fh.stat() catch return r(0xFFFF_FFFF, args)).size;
        const h = allocFileHandle(.{ .file = fh, .size = sz, .pos = 0 });
        std.debug.print("[file] CreateFileA \"{s}\" -> h=0x{x} size={d}\n", .{ win, h, sz });
        return r(h, args);
    }
    if (eq(f, "ReadFile")) {
        const h = arg(cpu, 0);
        const buf = arg(cpu, 1);
        const want = arg(cpu, 2);
        const gotp = arg(cpu, 3);
        const of = getFileHandle(h) orelse { if (valid(cpu, gotp, 4)) wr(cpu, gotp, 0); return r(0, args); };
        var tmp: [65536]u8 = undefined;
        const want2 = @min(want, tmp.len);
        const n = of.file.readAll(tmp[0..want2]) catch 0;
        if (valid(cpu, buf, n)) @memcpy(cpu.mem.buf[buf .. buf + n], tmp[0..n]);
        of.pos += n;
        if (valid(cpu, gotp, 4)) wr(cpu, gotp, @intCast(n));
        return r(1, args);
    }
    if (eq(f, "SetFilePointer")) {
        const h = arg(cpu, 0);
        const dist: i32 = @bitCast(arg(cpu, 1));
        const method = arg(cpu, 3);
        const of = getFileHandle(h) orelse return r(0xFFFF_FFFF, args);
        const base: i64 = switch (method) { 1 => @intCast(of.pos), 2 => @intCast(of.size), else => 0 };
        const np: i64 = base + dist;
        if (np >= 0) { of.pos = @intCast(np); of.file.seekTo(@intCast(np)) catch {}; }
        return r(@truncate(@as(u64, @intCast(of.pos))), args);
    }
    if (eq(f, "GetFileSize")) {
        const h = arg(cpu, 0);
        const highp = arg(cpu, 1);
        const of = getFileHandle(h) orelse return r(0xFFFF_FFFF, args);
        if (valid(cpu, highp, 4)) wr(cpu, highp, @truncate(of.size >> 32));
        return r(@truncate(of.size), args);
    }
    if (eq(f, "CloseHandle")) {
        const h = arg(cpu, 0);
        if (getFileHandle(h)) |of| { of.file.close(); of.* = undefined; open_files[h - 0x401] = null; }
        return r(1, args);
    }
    if (eq(f, "GetFileAttributesA")) {
        const np = arg(cpu, 0);
        if (!valid(cpu, np, 1) or game_dir.len == 0) return r(0xFFFF_FFFF, args);
        const win = std.mem.sliceTo(cpu.mem.buf[np..], 0);
        var pbuf: [4200]u8 = undefined;
        const p = translateWinPath(win, &pbuf);
        _ = std.fs.cwd().statFile(p) catch return r(0xFFFF_FFFF, args);
        return r(0x80, args); // FILE_ATTRIBUTE_NORMAL
    }    if (eq(f, "GetCPInfo")) {
        // Preenche CPINFO para o code page 1252 (ver GetACP). O CRT itera
        // LeadByte[] até o primeiro 0; MaxCharSize=1 é correto p/ 1252.
        const p = arg(cpu, 0);
        if (valid(cpu, p, 12)) {
            @memset(cpu.mem.buf[p .. p + 12], 0);
            wr(cpu, p, 1);      // MaxCharSize = 1
            // DefaultChar[2] e LeadByte[MAX_LEADBYTES=12] ficam zerados.
        }
        return r(1, args);
    }
    if (eq(f, "GetModuleFileNameA")) {
        // Copia "C:\\GAME\\GAME.EXE" para o buffer e devolve o nº de chars.
        const dst = arg(cpu, 0);
        const cap = arg(cpu, 1);
        const path = "C:\\GAME\\GAME.EXE";
        var n: u32 = @intCast(path.len);
        if (cap != 0 and n >= cap) n = cap - 1;
        if (valid(cpu, dst, n + 1) and n > 0) {
            @memcpy(cpu.mem.buf[dst .. dst + n], path[0..n]);
            cpu.mem.wr8(dst + n, 0);
        }
        return r(n, args);
    }
    if (eq(f, "GetModuleFileNameW")) {
        const dst = arg(cpu, 0);
        const cap = arg(cpu, 1);
        const path = "C:\\GAME\\GAME.EXE";
        var n: u32 = @intCast(path.len);
        if (cap != 0 and n >= cap) n = cap - 1;
        if (valid(cpu, dst, (n + 1) * 2) and n > 0) {
            var i: u32 = 0;
            while (i < n) : (i += 1) {
                const ch: u16 = path[i];
                cpu.mem.wr8(dst + i * 2, @truncate(ch));
                cpu.mem.wr8(dst + i * 2 + 1, 0);
            }
            cpu.mem.wr8(dst + n * 2, 0);
            cpu.mem.wr8(dst + n * 2 + 1, 0);
        }
        return r(n, args);
    }
    if (eq(f, "LCMapStringW") or eq(f, "LCMapStringA")) {
        // Assinatura (6 args): Locale, dwMapFlags, lpSrcStr, cchSrc, lpDestStr, cchDest.
        const is_w = eq(f, "LCMapStringW");
        const unit: u32 = if (is_w) 2 else 1;
        const in = arg(cpu, 2);
        const cch_src: i32 = @bitCast(arg(cpu, 3));
        const dst = arg(cpu, 4);
        const cch_dst: i32 = @bitCast(arg(cpu, 5));
        std.debug.print("[LCMapString{s}] in=0x{x} cchSrc={d} dst=0x{x} cchDst={d} flags=0x{x}\n", .{ if (is_w) "W" else "A", in, cch_src, dst, cch_dst, arg(cpu, 1) });
        std.debug.print("   esp=0x{x} ebp=0x{x} ret=0x{x}\n", .{ cpu.regs[4], cpu.regs[5], cpu.mem.rd32(cpu.regs[4]) });
        // Comprimento efetivo da origem.
        var n: i32 = cch_src;
        if (cch_src < 0) {
            n = 0;
            while (valid(cpu, in + @as(u32, @intCast(n)) * unit, unit)) : (n += 1) {
                const ch: u32 = if (is_w)
                    (cpu.mem.rd8(in + @as(u32, @intCast(n)) * 2) | (@as(u32, cpu.mem.rd8(in + @as(u32, @intCast(n)) * 2 + 1)) << 8))
                else
                    cpu.mem.rd8(in + @as(u32, @intCast(n)));
                if (ch == 0) { n += 1; break; }
            }
        }
        if (dst == 0 or cch_dst <= 0) return r(@intCast(@max(n, 0)), args); // consulta de tamanho
        var cnt: i32 = @max(n, 0);
        if (cnt > cch_dst) cnt = cch_dst;
        var i: u32 = 0;
        while (i < @as(u32, @intCast(cnt))) : (i += 1) {
            if (is_w) {
                const ch0 = cpu.mem.rd8(in + i * 2);
                const ch1 = cpu.mem.rd8(in + i * 2 + 1);
                cpu.mem.wr8(dst + i * 2, ch0);
                cpu.mem.wr8(dst + i * 2 + 1, ch1);
            } else {
                cpu.mem.wr8(dst + i, cpu.mem.rd8(in + i));
            }
        }
        return r(@intCast(@max(n, 0)), args);
    }
    if (eq(f, "FreeEnvironmentStringsW") or eq(f, "FreeEnvironmentStringsA")) return r(1, args);
    // ---- ADVAPI32 (registry): o jogo persiste config; devolvemos sucesso "vazio" ----
    if (eq(f, "RegOpenKeyA") or eq(f, "RegOpenKeyExA") or eq(f, "RegCreateKeyA") or eq(f, "RegCreateKeyExA")) {
        const phk = if (eq(f, "RegCreateKeyExA")) arg(cpu, 0) else arg(cpu, 0);
        _ = phk;
        // Devolve um pseudo-handle de chave via out param (último/lógico).
        const out = if (eq(f, "RegCreateKeyExA")) arg(cpu, 6) else arg(cpu, 2);
        if (eq(f, "RegOpenKeyA") or eq(f, "RegOpenKeyExA")) {
            // HK* já é um pseudo-handle; devolve NULL (não achou) para o jogo usar defaults.
            if (valid(cpu, out, 4)) wr(cpu, out, 0);
            return r(2, args); // ERROR_FILE_NOT_FOUND — o jogo cai no default
        }
        if (valid(cpu, out, 4)) wr(cpu, out, 0x0BAD_1000);
        return r(0, args); // ERROR_SUCCESS
    }
    if (eq(f, "RegQueryValueExA") or eq(f, "RegQueryValueExW")) {
        const typ = arg(cpu, 4);
        if (valid(cpu, typ, 4)) wr(cpu, typ, 1); // REG_SZ
        return r(2, args); // ERROR_FILE_NOT_FOUND
    }
    if (eq(f, "RegSetValueExA") or eq(f, "RegDeleteKeyA") or eq(f, "RegDeleteValueA")) return r(0, args);
    if (eq(f, "RegCloseKey")) return r(0, args);
    if (eq(f, "RegEnumKeyA") or eq(f, "RegEnumValueA")) return r(259, args); // ERROR_NO_MORE_ITEMS
    // ---- ole32 ----
    if (eq(f, "CoInitialize") or eq(f, "CoUninitialize")) return r(0, args);
    if (eq(f, "CoCreateInstance")) return r(0x80040154, args); // REGDB_E_CLASSNOTREG
    if (eq(f, "CoTaskMemAlloc")) return r(bump(arg(cpu, 0)), args);
    if (eq(f, "CoTaskMemFree")) return r(0, args);
    // ---- USER32 (janela/mensagens/teclado) ----
    if (eq(f, "CreateWindowExA") or eq(f, "CreateWindowExW")) {
        // Devolve um HWND sintético (não nulo) para o jogo seguir o init gráfico.
        const id = next_handle; next_handle += 1;
        return r(id, args);
    }
    if (eq(f, "RegisterClassExA") or eq(f, "RegisterClassExW")) return r(1, args);
    if (eq(f, "DefWindowProcA") or eq(f, "DefWindowProcW")) return r(0, args);
    if (eq(f, "DestroyWindow")) return r(1, args);
    if (eq(f, "ShowWindow")) return r(0, args);
    if (eq(f, "UpdateWindow") or eq(f, "InvalidateRect") or eq(f, "ValidateRect")) return r(1, args);
    if (eq(f, "GetClientRect") or eq(f, "GetWindowRect")) {
        const p = arg(cpu, 1);
        if (valid(cpu, p, 16)) { wr(cpu, p, 0); wr(cpu, p + 4, 0); wr(cpu, p + 8, 1024); wr(cpu, p + 12, 768); }
        return r(1, args);
    }
    if (eq(f, "AdjustWindowRect") or eq(f, "AdjustWindowRectEx")) return r(1, args);
    if (eq(f, "GetSystemMetrics")) {
        // 0=largura, 1=altura da tela. O init gráfico decide a resolução por aqui.
        const idx = arg(cpu, 0);
        return r(switch (idx) { 0 => 1024, 1 => 768, else => 0 }, args);
    }
    if (eq(f, "GetForegroundWindow")) return r(0x0A0A_0001, args);
    if (eq(f, "GetDesktopWindow")) return r(0x0A0A_0002, args);
    if (eq(f, "GetWindowLongA") or eq(f, "GetWindowLongW")) return r(0, args);
    if (eq(f, "SetWindowLongA") or eq(f, "SetWindowLongW")) return r(0, args);
    if (eq(f, "SetWindowPos") or eq(f, "ShowCursor") or eq(f, "SetCapture") or eq(f, "ReleaseCapture")) return r(0, args);
    if (eq(f, "GetCursorPos") or eq(f, "SetCursorPos") or eq(f, "ClientToScreen") or eq(f, "ScreenToClient")) {
        const p = arg(cpu, 0);
        if (valid(cpu, p, 8)) { wr(cpu, p, 0); wr(cpu, p + 4, 0); }
        return r(1, args);
    }
    if (eq(f, "GetMenu")) return r(0, args);
    if (eq(f, "LoadIconA") or eq(f, "LoadIconW")) return r(0x0A0A_0003, args);
    if (eq(f, "LoadCursorA") or eq(f, "LoadCursorW")) return r(0x0A0A_0004, args);
    if (eq(f, "IsIconic")) return r(0, args);
    if (eq(f, "PtInRect")) return r(1, args);
    if (eq(f, "MapVirtualKeyA") or eq(f, "MapVirtualKeyW")) return r(0, args);
    if (eq(f, "CharUpperA") or eq(f, "CharUpperW") or eq(f, "CharLowerA")) return r(arg(cpu, 0), args);
    if (eq(f, "MessageBoxA") or eq(f, "MessageBoxW")) return r(1, args); // IDOK
    if (eq(f, "PeekMessageA") or eq(f, "PeekMessageW")) return r(0, args); // sem mensagens
    if (eq(f, "GetMessageA") or eq(f, "GetMessageW")) return r(0, args);
    if (eq(f, "DispatchMessageA") or eq(f, "TranslateMessage")) return r(0, args);
    if (eq(f, "PostQuitMessage")) return r(0, args);
    if (eq(f, "SendMessageA") or eq(f, "SendMessageW")) return r(0, args);
    if (eq(f, "wsprintfA") or eq(f, "wsprintfW")) return r(0, args);
    // ---- KERNEL32 diversos ----
    if (eq(f, "ChangeDisplaySettingsA")) return r(0, args); // DISP_CHANGE_SUCCESSFUL
    if (eq(f, "EnumDisplaySettingsA") or eq(f, "EnumDisplaySettingsW")) return r(0, args);
    if (eq(f, "IsBadCodePtr") or eq(f, "IsBadReadPtr") or eq(f, "IsBadWritePtr")) return r(0, args);
    if (eq(f, "VirtualProtect")) {
        const old = arg(cpu, 3);
        if (valid(cpu, old, 4)) wr(cpu, old, 0x40); // PAGE_EXECUTE_READWRITE
        return r(1, args);
    }
    if (eq(f, "VirtualQuery")) {
        const p = arg(cpu, 1);
        if (valid(cpu, p, 28)) {
            @memset(cpu.mem.buf[p .. p + 28], 0);
            wr(cpu, p, arg(cpu, 0));      // BaseAddress
            wr(cpu, p + 12, 0x1000_0000); // RegionSize
            wr(cpu, p + 16, 0x04);        // MEM_COMMIT
            wr(cpu, p + 20, 0x40);        // PAGE_EXECUTE_READWRITE
        }
        return r(28, args);
    }
    if (eq(f, "SetEnvironmentVariableA") or eq(f, "SetEnvironmentVariableW")) return r(1, args);
    if (eq(f, "SetStdHandle")) return r(1, args);
    if (eq(f, "GetTimeZoneInformation")) return r(0, args);
    if (eq(f, "RaiseException")) {
        core.log.warn("[guest] RaiseException code=0x{x}", .{arg(cpu, 0)});
        return r(0, args);
    }
    if (eq(f, "RtlUnwind")) return r(0, args);
    if (eq(f, "CancelIo") or eq(f, "GetOverlappedResult") or eq(f, "ReadFileEx")) return r(0, args);
    // ---- binkw32 (stub: sem vídeo) e d3d8 ----
    if (eq(f, "_BinkOpen") or eq(f, "_BinkOpenDirectSound") or eq(f, "_BinkSetSoundSystem")) return r(0, args);
    if (eq(f, "_BinkClose") or eq(f, "_BinkDoFrame") or eq(f, "_BinkNextFrame") or eq(f, "_BinkWait") or eq(f, "_BinkCopyToBuffer")) return r(0, args);
    if (eq(f, "Direct3DCreate8")) {
        core.log.info("[guest] *** Direct3DCreate8 chamado pelo JOGO ***", .{});
        return r(0, args); // TODO: ligar ao DXVK real (gfx/dxvk.zig)
    }
    if (eq(f, "SetThreadPriority") or eq(f, "GetThreadPriority")) return r(if (eq(f, "GetThreadPriority")) @as(u32, 0) else 1, args);
    if (eq(f, "ExitProcess") or eq(f, "TerminateProcess")) {
        core.log.warn("[guest] ExitProcess({d}) — o jogo encerrou (código {d})", .{ arg(cpu, 0), arg(cpu, 0) });
        return r(0, args);
    }
    if (eq(f, "GetLocaleInfoA")) return copyStr(cpu, arg(cpu, 2), "C", args);
    if (eq(f, "CompareStringA") or eq(f, "CompareStringW")) return r(2, args); // CSTR_EQUAL
    if (eq(f, "WideCharToMultiByte") or eq(f, "MultiByteToWideChar")) {
        // Conversão CP1252/ASCII. cch==-1 => string NUL-terminada (inclui o NUL).
        const is_w2m = eq(f, "WideCharToMultiByte");
        const src = arg(cpu, 2);
        const src_len: i32 = @bitCast(arg(cpu, 3));
        const dst = arg(cpu, 4);
        const dst_cap: i32 = @bitCast(arg(cpu, 5));
        const src_unit: u32 = if (is_w2m) 2 else 1; // wide=2 bytes, ansi=1 byte
        // Descobre o comprimento efetivo.
        var n: i32 = src_len;
        if (src_len < 0) {
            n = 0;
            while (valid(cpu, src + @as(u32, @intCast(n)) * src_unit, src_unit)) : (n += 1) {
                const ch: u32 = if (is_w2m) (cpu.mem.rd8(src + @as(u32, @intCast(n)) * 2) | (@as(u32, cpu.mem.rd8(src + @as(u32, @intCast(n)) * 2 + 1)) << 8)) else cpu.mem.rd8(src + @as(u32, @intCast(n)));
                if (ch == 0) { n += 1; break; }
            }
        }
        if (dst == 0 or dst_cap <= 0) return r(@intCast(@max(n, 0)), args); // só consulta de tamanho
        var out: i32 = 0;
        while (out < n and out < dst_cap) : (out += 1) {
            const ch: u32 = if (is_w2m) (cpu.mem.rd8(src + @as(u32, @intCast(out)) * 2) | (@as(u32, cpu.mem.rd8(src + @as(u32, @intCast(out)) * 2 + 1)) << 8)) else cpu.mem.rd8(src + @as(u32, @intCast(out)));
            if (is_w2m) {
                cpu.mem.wr8(dst + @as(u32, @intCast(out)), @truncate(ch & 0xFF)); // cp1252 ASCII-ish
            } else {
                cpu.mem.wr8(dst + @as(u32, @intCast(out)) * 2, @truncate(ch & 0xFF));
                cpu.mem.wr8(dst + @as(u32, @intCast(out)) * 2 + 1, 0);
            }
        }
        return r(@intCast(@max(n, 0)), args);
    }
    if (eq(f, "GetEnvironmentStrings") or eq(f, "GetEnvironmentStringsW")) {
        const is_w = eq(f, "GetEnvironmentStringsW");
        const vars = [_][]const u8{
            "PATH=C:\\WINDOWS\\SYSTEM32;C:\\GAME",
            "SystemRoot=C:\\WINDOWS",
            "windir=C:\\WINDOWS",
            "TEMP=C:\\WINDOWS\\TEMP",
            "TMP=C:\\WINDOWS\\TEMP",
        };
        if (is_w) {
            // Bloco UTF-16LE com NUL entre vars e NUL NUL no fim.
            var total: usize = 0;
            for (vars) |v| total += (v.len + 1) * 2;
            total += 2; // NUL final extra
            const p = bump(@intCast(total));
            if (valid(cpu, p, total)) {
                var off: u32 = 0;
                for (vars) |v| {
                    for (v) |ch| { cpu.mem.wr8(p + off, ch); cpu.mem.wr8(p + off + 1, 0); off += 2; }
                    cpu.mem.wr8(p + off, 0); cpu.mem.wr8(p + off + 1, 0); off += 2;
                }
                cpu.mem.wr8(p + off, 0); cpu.mem.wr8(p + off + 1, 0);
            }
            return r(p, args);
        } else {
            var total: usize = 0;
            for (vars) |v| total += v.len + 1;
            total += 1;
            const p = bump(@intCast(total));
            if (valid(cpu, p, total)) {
                var off: u32 = 0;
                for (vars) |v| { @memcpy(cpu.mem.buf[p + off .. p + off + v.len], v); off += @intCast(v.len); cpu.mem.wr8(p + off, 0); off += 1; }
                cpu.mem.wr8(p + off, 0);
            }
            return r(p, args);
        }
    }

    if (eq(f, "GetStdHandle")) return r(0x0B, args); // pseudo-handle (stdout)
    if (eq(f, "GetFileType")) return r(2, args); // FILE_TYPE_CHAR
    if (eq(f, "LoadLibraryA") or eq(f, "GetModuleHandleW")) return r(0x00400000, args);
    if (eq(f, "GetProcAddress")) {
        const namep = arg(cpu, 1);
        if (valid(cpu, namep, 1)) {
            const s = std.mem.sliceTo(cpu.mem.buf[namep..], 0);
            std.debug.print("[GetProcAddress] \"{s}\" -> NULL\n", .{s});
        } else {
            std.debug.print("[GetProcAddress] ord {d} -> NULL\n", .{namep});
        }
        return r(0, args); // NULL: usa o fallback do CRT
    }
    if (eq(f, "FreeLibrary")) return r(1, args);

    return .{ .handled = false, .ret = 0, .args = args };
}

fn eq(a: []const u8, b: []const u8) bool { return std.mem.eql(u8, a, b); }
fn r(v: u32, a: u8) Result { return .{ .handled = true, .ret = v, .args = a }; }
fn valid(cpu: *Cpu, p: u32, n: usize) bool { return p != 0 and @as(usize, p) + n <= cpu.mem.buf.len; }
pub fn heapTop() u32 {
    return heap_cur;
}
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
