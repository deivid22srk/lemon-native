//! gfx/dxvk.zig — cola D3D8 → DXVK (dxvk-native). Madagascar importa APENAS
//! `d3d8.dll!Direct3DCreate8` (ver PORT.md/docs/IMPORTS.md).
//!
//! Estado (ver docs/DECISIONS.md D1):
//! - DXVK ≥ 2.4 tem backend D3D8 nativo; o fork `native-1.9.2b` usado por ports
//!   Android só traz `libdxvk_d3d9.so` → precisamos do wrapper **d8vk** (D3D8→D3D9).
//! - No app, o runtime resolve o import `Direct3DCreate8` para este shim, que
//!   carrega o `libdxvk_d3d8.so` (ou d8vk) e delega.
const std = @import("std");
const core = @import("core");

/// Driver Vulkan selecionável (Turnip recomendado). No Android a lib do driver é
/// carregada por adrenotools; aqui só guardamos a escolha.
pub const Driver = enum { turnip, system };

pub const Gfx = struct {
    driver: Driver = .turnip,
    lib_d3d8: ?std.DynLib = null,

    /// Carrega a camada D3D8. `dir` = pasta com as libs (jniLibs no Android).
    pub fn init(dir: []const u8) !Gfx {
        var g = Gfx{};
        var buf: [512]u8 = undefined;
        const p8 = std.fmt.bufPrint(&buf, "{s}/libdxvk_d3d8.so", .{dir}) catch return error.PathTooLong;
        g.lib_d3d8 = std.DynLib.open(p8) catch |e| {
            core.log.warn("gfx: libdxvk_d3d8.so não encontrada ({}) — D3D8 indisponível", .{e});
            return g;
        };
        core.log.info("gfx: camada D3D8 carregada de {s}", .{p8});
        return g;
    }

    pub fn deinit(self: *Gfx) void {
        if (self.lib_d3d8) |*l| l.close();
    }

    /// Ponte para `Direct3DCreate8`. Chamada pelo shim de d3d8.
    pub fn direct3DCreate8(self: *Gfx, sdk_version: u32) ?*anyopaque {
        const f = (self.lib_d3d8 orelse return null).lookup(*const fn (u32) callconv(.C) ?*anyopaque, "Direct3DCreate8") orelse {
            core.log.warn("gfx: símbolo Direct3DCreate8 ausente", .{});
            return null;
        };
        return f(sdk_version);
    }
};
