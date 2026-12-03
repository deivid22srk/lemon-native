//! gfx/dxvk.zig — ponte D3D8 → DXVK real.
//!
//! O interpretador roda o `Game.exe` (PE i386) DENTRO de um processo host x86_64.
//! O DXVK nativo host também é x86_64 → podemos carregá-lo com `dlopen` e chamar
//! `Direct3DCreate8` de verdade, obtendo ponteiros `IDirect3D8*`/`IDirect3DDevice8*`
//! do DXVK. Como os ponteiros do DXVK são de 64 bits e o guest é 32 bits, mantemos
//! uma **tabela de handle**: o guest vê um handle de 32 bits; traduzimos para o
//! ponteiro real ao chamar o DXVK.
//!
//! Esta camada é usada quando `LEMON_DXVK=1` (host de dev). No Android o DXVK é
//! `libdxvk_d3d8.so` aarch64, carregado igualmente por `std.DynLib`.
const std = @import("std");
const core = @import("core");

/// Número máximo de objetos DXVK vivos (device, buffers, texturas, surfaces…).
const MAX_HANDLES: usize = 4096;

pub const Handle = u32;

pub const Backend = struct {
    lib: ?std.DynLib = null,
    d3d: ?*anyopaque = null,
    /// handle(guest) → ponteiro real. handle = index+1 (0 = NULL).
    ptrs: [MAX_HANDLES]?*anyopaque = [_]?*anyopaque{null} ** MAX_HANDLES,
    kinds: [MAX_HANDLES]u8 = [_]u8{0} ** MAX_HANDLES,
    nh: usize = 0,
    /// vtable real do D3D/D3D9 bridge — ponteiros de função nativos.
    create8: ?*const fn (u32) callconv(.C) ?*anyopaque = null,

    pub fn init(self: *Backend, path: []const u8) bool {
        self.lib = std.DynLib.open(path) catch |e| {
            core.log.warn("dxvk: não abriu {s}: {}", .{ path, e });
            return false;
        };
        const f = self.lib.?.lookup(*const fn (u32) callconv(.C) ?*anyopaque, "Direct3DCreate8") orelse {
            core.log.warn("dxvk: símbolo Direct3DCreate8 ausente", .{});
            return false;
        };
        self.create8 = f;
        self.d3d = f(220); // D3D_SDK_VERSION = 220 (D3D8)
        if (self.d3d == null) {
            core.log.warn("dxvk: Direct3DCreate8 devolveu NULL", .{});
            return false;
        }
        core.log.info("dxvk: Direct3DCreate8 real OK (@{*})", .{self.d3d});
        return true;
    }

    pub fn deinit(self: *Backend) void {
        if (self.lib) |*l| l.close();
    }

    pub fn addHandle(self: *Backend, p: ?*anyopaque, kind: u8) Handle {
        if (p == null) return 0;
        const h: Handle = @intCast(self.nh + 1);
        self.ptrs[self.nh] = p;
        self.kinds[self.nh] = kind;
        self.nh += 1;
        return h;
    }
    pub fn resolve(self: *Backend, h: Handle) ?*anyopaque {
        if (h == 0 or h > self.nh) return null;
        return self.ptrs[h - 1];
    }
};

/// Chama um método de vtable nativa (stdcall/cdecl do host x86_64 → SysV; o DXVK
/// nativo usa a convenção C do host). `method` = índice; `args` = argumentos
/// nativos já marshallados. Devolve o HRESULT/valor.
pub fn callIface(obj: ?*anyopaque, method: usize) usize {
    const o = obj orelse return 0;
    const vt: *[*]const usize = @ptrCast(@alignCast(o));
    const fnptr = vt[0][method];
    const f: *const fn (?*anyopaque) callconv(.C) usize = @ptrFromInt(fnptr);
    return f(o);
}
