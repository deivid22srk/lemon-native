//! gfx/com.zig — objetos COM-sombra para D3D8.
//!
//! O interpretador roda o `Game.exe` (PE i386) DENTRO de um processo host x86_64.
//! O jogo chama a API gráfica por ponteiro de vtable (`call [edx+off]`). Aqui
//! criamos "objetos sombra" na memória do guest: um ponteiro p/ uma vtable de
//! 32 bits cujos slots são **thunks** (endereços guest) que o interpretador
//! intercepta. Cada thunk = (kind, método) → despachamos para um handler que lê
//! os argumentos da pilha do guest, chama o backend (DXVK real ou stub de log) e
//! devolve o resultado com retorno stdcall.
//!
//! O `this` chega como 1º argumento na pilha (`STDMETHODCALLTYPE` = stdcall).
//! Assim a vtable pode ser **compartilhada por kind**: a instância é identificada
//! pelo próprio `this`, que consultamos numa tabela de objetos vivos.
const std = @import("std");

/// Ordem dos métodos nas vtables (extraída de include/native/directx/d3d8.h).
pub const Kind = enum(u8) {
    d3d8, // IDirect3D8 (16 métodos)
    device8, // IDirect3DDevice8 (97)
    swapchain8, // 5
    surface8, // 11
    vertexbuf8, // 14
    indexbuf8, // 14
    texture8, // 19
    volumetex8, // 19
    cubetex8, // 19
    volume8, // 11
};

pub fn methodCount(k: Kind) u16 {
    return switch (k) {
        .d3d8 => 16,
        .device8 => 97,
        .swapchain8 => 5,
        .surface8 => 11,
        .vertexbuf8 => 14,
        .indexbuf8 => 14,
        .texture8 => 19,
        .volumetex8 => 19,
        .cubetex8 => 19,
        .volume8 => 11,
    };
}

pub fn kindName(k: Kind) []const u8 {
    return switch (k) {
        .d3d8 => "IDirect3D8",
        .device8 => "IDirect3DDevice8",
        .swapchain8 => "IDirect3DSwapChain8",
        .surface8 => "IDirect3DSurface8",
        .vertexbuf8 => "IDirect3DVertexBuffer8",
        .indexbuf8 => "IDirect3DIndexBuffer8",
        .texture8 => "IDirect3DTexture8",
        .volumetex8 => "IDirect3DVolumeTexture8",
        .cubetex8 => "IDirect3DCubeTexture8",
        .volume8 => "IDirect3DVolume8",
    };
}

/// Nome do método por (kind, índice) — para log/evidência. Vazio = "?".
pub fn methodName(k: Kind, i: u16) []const u8 {
    const d3d8 = [_][]const u8{
        "QueryInterface", "AddRef", "Release", "RegisterSoftwareDevice",
        "GetAdapterCount", "GetAdapterIdentifier", "GetAdapterModeCount", "EnumAdapterModes",
        "GetAdapterDisplayMode", "CheckDeviceType", "CheckDeviceFormat",
        "CheckDeviceMultiSampleType", "CheckDepthStencilMatch", "GetDeviceCaps",
        "GetAdapterMonitor", "CreateDevice",
    };
    const device8 = [_][]const u8{
        "QueryInterface", "AddRef", "Release", "TestCooperativeLevel",
        "GetAvailableTextureMem", "ResourceManagerDiscardBytes", "GetDirect3D", "GetDeviceCaps",
        "GetDisplayMode", "GetCreationParameters", "SetCursorProperties", "SetCursorPosition",
        "ShowCursor", "CreateAdditionalSwapChain", "Reset", "Present", "GetBackBuffer",
        "GetRasterStatus", "SetGammaRamp", "GetGammaRamp", "CreateTexture", "CreateVolumeTexture",
        "CreateCubeTexture", "CreateVertexBuffer", "CreateIndexBuffer", "CreateRenderTarget",
        "CreateDepthStencilSurface", "CreateImageSurface", "CopyRects", "UpdateTexture",
        "GetFrontBuffer", "SetRenderTarget", "GetRenderTarget", "GetDepthStencilSurface",
        "BeginScene", "EndScene", "Clear", "SetTransform", "GetTransform", "MultiplyTransform",
        "SetViewport", "GetViewport", "SetMaterial", "GetMaterial", "SetLight", "GetLight",
        "LightEnable", "GetLightEnable", "SetClipPlane", "GetClipPlane", "SetRenderState",
        "GetRenderState", "BeginStateBlock", "EndStateBlock", "ApplyStateBlock",
        "CaptureStateBlock", "DeleteStateBlock", "CreateStateBlock", "SetClipStatus",
        "GetClipStatus", "GetTexture", "SetTexture", "GetTextureStageState",
        "SetTextureStageState", "ValidateDevice", "GetInfo", "SetPaletteEntries",
        "GetPaletteEntries", "SetCurrentTexturePalette", "GetCurrentTexturePalette",
        "DrawPrimitive", "DrawIndexedPrimitive", "DrawPrimitiveUP", "DrawIndexedPrimitiveUP",
        "ProcessVertices", "CreateVertexShader", "SetVertexShader", "GetVertexShader",
        "DeleteVertexShader", "SetVertexShaderConstant", "GetVertexShaderConstant",
        "GetVertexShaderDeclaration", "GetVertexShaderFunction", "SetStreamSource",
        "GetStreamSource", "SetIndices", "GetIndices", "CreatePixelShader", "SetPixelShader",
        "GetPixelShader", "DeletePixelShader", "SetPixelShaderConstant", "GetPixelShaderConstant",
        "GetPixelShaderFunction", "DrawRectPatch", "DrawTriPatch", "DeletePatch",
    };
    return switch (k) {
        .d3d8 => if (i < d3d8.len) d3d8[i] else "?",
        .device8 => if (i < device8.len) device8[i] else "?",
        .swapchain8 => switch (i) {
            0 => "QueryInterface", 1 => "AddRef", 2 => "Release", 3 => "Present", 4 => "GetBackBuffer", else => "?",
        },
        .surface8 => switch (i) {
            0 => "QueryInterface", 1 => "AddRef", 2 => "Release", 3 => "GetDevice", 4 => "SetPrivateData",
            5 => "GetPrivateData", 6 => "FreePrivateData", 7 => "GetContainer", 8 => "GetDesc",
            9 => "LockRect", 10 => "UnlockRect", else => "?",
        },
        else => switch (i) {
            0 => "QueryInterface", 1 => "AddRef", 2 => "Release", 3 => "GetDevice",
            4 => "SetPrivateData", 5 => "GetPrivateData", 6 => "FreePrivateData",
            8 => "GetPriority", 9 => "SetPriority", 11 => "GetType",
            12 => "Lock", 13 => "Unlock", 14 => "GetDesc",
            15 => "GetLevelDesc", 16 => "GetSurfaceLevel", 17 => "LockRect", 18 => "UnlockRect",
            else => "?",
        },
    };
}

/// Quantos argumentos (além do `this`) cada método consome — p/ ajustar o ESP no
/// retorno stdcall. Baseado nas assinaturas de d3d8.h.
pub fn argCount(k: Kind, i: u16) u8 {
    return switch (k) {
        .d3d8 => switch (i) {
            0 => 2, 1 => 0, 2 => 0, 3 => 1, 4 => 0, 5 => 3, 6 => 1, 7 => 3, 8 => 2, 9 => 5,
            10 => 6, 11 => 5, 12 => 5, 13 => 3, 14 => 1, 15 => 6, else => 0,
        },
        .device8 => switch (i) {
            0 => 2, 1 => 0, 2 => 0, 3 => 0, 4 => 0, 5 => 1, 6 => 1, 7 => 1, 8 => 1, 9 => 1,
            10 => 3, 11 => 3, 12 => 1, 13 => 2, 14 => 1, 15 => 4, 16 => 3, 17 => 1, 18 => 2,
            19 => 1, 20 => 7, 21 => 8, 22 => 7, 23 => 5, 24 => 5, 25 => 6, 26 => 5, 27 => 4,
            28 => 5, 29 => 2, 30 => 1, 31 => 2, 32 => 1, 33 => 1, 34 => 0, 35 => 0, 36 => 4,
            37 => 2, 38 => 2, 39 => 2, 40 => 1, 41 => 1, 42 => 1, 43 => 1, 44 => 2, 45 => 2,
            46 => 2, 47 => 2, 48 => 2, 49 => 2, 50 => 2, 51 => 2, 52 => 0, 53 => 1, 54 => 1,
            55 => 1, 56 => 1, 57 => 2, 58 => 1, 59 => 1, 60 => 2, 61 => 2, 62 => 3, 63 => 3,
            64 => 1, 65 => 3, 66 => 2, 67 => 2, 68 => 1, 69 => 1, 70 => 4, 71 => 6, 72 => 4,
            73 => 5, 74 => 7, 75 => 2, 76 => 1, 77 => 1, 78 => 1, 79 => 3, 80 => 3, 81 => 2,
            82 => 2, 83 => 3, 84 => 2, 85 => 2, 86 => 1, 87 => 2, 88 => 1, 89 => 1, 90 => 1,
            91 => 3, 92 => 3, 93 => 1, 94 => 5, 95 => 5, 96 => 1, else => 0,
        },
        .swapchain8 => switch (i) { 0 => 2, 1 => 0, 2 => 0, 3 => 4, 4 => 3, else => 0 },
        .surface8 => switch (i) { 0 => 2, 1 => 0, 2 => 0, 3 => 1, 4 => 4, 5 => 4, 6 => 1, 7 => 2, 8 => 1, 9 => 3, 10 => 0, else => 0 },
        else => switch (i) {
            0 => 2, 1 => 0, 2 => 0, 3 => 1, 4 => 4, 5 => 4, 6 => 1, 8 => 0, 9 => 1, 11 => 0,
            12 => 3, 13 => 0, 14 => 1, 15 => 1, 16 => 2, 17 => 3, 18 => 0, else => 0,
        },
    };
}
