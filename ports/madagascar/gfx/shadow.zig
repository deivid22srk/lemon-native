//! gfx/shadow.zig — objetos COM-sombra D3D8 no interpretador.
//!
//! O jogo (PE i386) roda dentro do interpretador; ele obtém de `Direct3DCreate8`
//! um ponteiro para um objeto COM e chama os métodos por `call [vtbl+off]`. Aqui
//! criamos objetos **sombra** na memória do guest:
//!
//!   obj_va  -> [ vtbl_va ]               (o ponteiro COM aponta p/ lpVtbl)
//!   vtbl_va + i*4 = thunk_va(kind, i)    (endereço guest interceptado)
//!
//! Cada thunk identifica (Kind, método). Ao cair nele, lemos `this`/args da pilha
//! do guest, **registramos a chamada** (evidência do pipeline REAL do jogo) e
//! devolvemos um resultado plausível (criando objetos-filhos quando aplicável).
//! Isto permite o engine avançar e revelar exatamente quais chamadas D3D8 ele usa
//! — a base para ligá-las ao DXVK real.
//!
//! Sem alocador: usa arrays fixos (o interpretador é um processo curto).
const std = @import("std");
const com = @import("com.zig");

pub const VT_BASE: u32 = 0x0700_0000; // vtables-sombra (16 kinds * 0x100 bytes)
pub const THUNK_BASE: u32 = 0x0710_0000; // thunks; kind k, método i → +k*0x4000 + i*16
pub const OBJ_BASE: u32 = 0x0720_0000; // objetos-sombra (16 bytes cada)
pub const KIND_STRIDE: u32 = 0x4000;
pub const OBJ_STRIDE: u32 = 16;
pub const MAX_OBJS: usize = 4096;
pub const MAX_CALLS: usize = 8192;

pub const Obj = struct { va: u32, kind: com.Kind };

pub const Shadow = struct {
    objs: [MAX_OBJS]Obj = undefined,
    nobjs: usize = 0,
    next_obj: u32 = OBJ_BASE,
    calls: [MAX_CALLS][]const u8 = undefined,
    call_args: [MAX_CALLS]u32 = undefined,
    ncalls: usize = 0,
    arena: std.heap.ArenaAllocator,
    // Parâmetros reais do CreateDevice do jogo (capturados em runtime).
    pp_backbuffer_width: u32 = 0,
    pp_backbuffer_height: u32 = 0,
    pp_format: u32 = 0,
    pp_backbuffer_count: u32 = 0,
    pp_swap_effect: u32 = 0,
    pp_windowed: u32 = 0,
    pp_auto_depth: u32 = 0,
    pp_depth_format: u32 = 0,
    pp_flags: u32 = 0,
    pp_refresh: u32 = 0,
    pp_interval: u32 = 0,
    pp_adapter: u32 = 0,
    pp_devtype: u32 = 0,
    pp_behavior: u32 = 0,

    /// Constrói as vtables-sombra na memória do guest. `mem` = buffer do guest.
    pub fn init(ally: std.mem.Allocator, mem: []u8) Shadow {
        const s = Shadow{ .arena = std.heap.ArenaAllocator.init(ally) };
        inline for (std.meta.fields(com.Kind)) |f| {
            const n = com.methodCount(@enumFromInt(f.value));
            const vt = VT_BASE + @as(u32, f.value) * KIND_STRIDE;
            var i: u16 = 0;
            while (i < n) : (i += 1) {
                const thunk = THUNK_BASE + @as(u32, f.value) * KIND_STRIDE + @as(u32, i) * 16;
                if (@as(usize, vt) + @as(usize, i) * 4 + 4 <= mem.len)
                    std.mem.writeInt(u32, mem[vt + @as(u32, i) * 4 ..][0..4], thunk, .little);
            }
        }
        return s;
    }

    pub fn vtblVa(k: com.Kind) u32 {
        return VT_BASE + @as(u32, @intFromEnum(k)) * KIND_STRIDE;
    }

    /// Se `eip` é um thunk, devolve (kind, método); senão null.
    pub fn thunkOf(eip: u32) ?struct { kind: com.Kind, method: u16 } {
        if (eip < THUNK_BASE or eip >= THUNK_BASE + 16 * KIND_STRIDE) return null;
        const off = eip - THUNK_BASE;
        const kind_idx: u32 = off / KIND_STRIDE;
        const rem = off % KIND_STRIDE;
        if (rem % 16 != 0) return null;
        const method: u16 = @intCast(rem / 16);
        const k: com.Kind = @enumFromInt(@as(u8, @intCast(kind_idx)));
        if (method >= com.methodCount(k)) return null;
        return .{ .kind = k, .method = method };
    }

    pub fn newObj(self: *Shadow, mem: []u8, k: com.Kind) u32 {
        const va = self.next_obj;
        self.next_obj += OBJ_STRIDE;
        if (self.nobjs < MAX_OBJS) {
            self.objs[self.nobjs] = .{ .va = va, .kind = k };
            self.nobjs += 1;
        }
        if (@as(usize, va) + 4 <= mem.len)
            std.mem.writeInt(u32, mem[va..][0..4], vtblVa(k), .little);
        return va;
    }

    pub fn find(self: *Shadow, va: u32) ?com.Kind {
        var i: usize = 0;
        while (i < self.nobjs) : (i += 1) if (self.objs[i].va == va) return self.objs[i].kind;
        return null;
    }

    fn record(self: *Shadow, kind: com.Kind, method: u16, a0: u32) void {
        if (self.ncalls >= MAX_CALLS) return;
        const n = com.methodName(kind, method);
        const s = std.fmt.allocPrint(self.arena.allocator(), "{s}::{s}", .{ com.kindName(kind), n }) catch return;
        self.calls[self.ncalls] = s;
        self.call_args[self.ncalls] = a0;
        self.ncalls += 1;
    }

    pub const Result = struct { ret: u32 = 0, args: u8 = 0, handled: bool = true };

    /// Despacha um thunk de método. `this` é o 1º arg (stdcall) na pilha do guest.
    /// `sp` = endereço de retorno; args em mem[sp+4], mem[sp+8], ...
    pub fn dispatch(self: *Shadow, mem: []u8, sp: u32, k: com.Kind, method: u16) Result {
        const this = rd(mem, sp + 4);
        const nargs = com.argCount(k, method);
        self.record(k, method, this);
        var r = Result{ .args = nargs };

        // Acesso a args: arg(i) = [sp + 8 + i*4] (i=0 é `this`).
        const a = struct {
            fn f(m: []u8, s: u32, i: u32) u32 {
                return rd(m, s + 8 + i * 4);
            }
        }.f;

        switch (k) {
            .d3d8 => switch (method) {
                4 => r.ret = 1, // GetAdapterCount → 1
                6 => r.ret = 1, // GetAdapterModeCount → 1
                7 => { // EnumAdapterModes(adapter, mode, *pMode)
                    const pm = a(mem, sp, 2);
                    wr(mem, pm, 1024); wr(mem, pm + 4, 768); wr(mem, pm + 8, 60); wr(mem, pm + 12, 22); // X8R8G8B8
                },
                8, 9, 10 => { // GetAdapterDisplayMode / CheckDeviceType / CheckDeviceFormat → OK
                },
                13 => { // GetDeviceCaps(adapter, type, *caps)
                    fillCaps(mem, a(mem, sp, 2));
                },
                15 => { // CreateDevice(Adapter,Type,hFocus,BFlags,pPP,ppDevice)
                    const pp_params = a(mem, sp, 4); // D3DPRESENT_PARAMETERS*
                    const pp_dev = a(mem, sp, 5); // IDirect3DDevice8**
                    const dev = self.newObj(mem, .device8);
                    wr(mem, pp_dev, dev);
                    // Captura os parâmetros reais do jogo (backbuffer/formato/modo).
                    self.pp_backbuffer_width = rd(mem, pp_params + 0x00);
                    self.pp_backbuffer_height = rd(mem, pp_params + 0x04);
                    self.pp_format = rd(mem, pp_params + 0x08);
                    self.pp_backbuffer_count = rd(mem, pp_params + 0x0C);
                    self.pp_swap_effect = rd(mem, pp_params + 0x14);
                    self.pp_windowed = rd(mem, pp_params + 0x1C);
                    self.pp_auto_depth = rd(mem, pp_params + 0x20);
                    self.pp_depth_format = rd(mem, pp_params + 0x24);
                    self.pp_flags = rd(mem, pp_params + 0x28);
                    self.pp_refresh = rd(mem, pp_params + 0x2C);
                    self.pp_interval = rd(mem, pp_params + 0x30);
                    self.pp_adapter = a(mem, sp, 0);
                    self.pp_devtype = a(mem, sp, 1);
                    self.pp_behavior = a(mem, sp, 3);
                },
                else => {},
            },
            .device8 => switch (method) {
                7 => fillCaps(mem, a(mem, sp, 1)), // GetDeviceCaps(pCaps)
                13 => { const pp = a(mem, sp, 1); const o = self.newObj(mem, .swapchain8); wr(mem, pp, o); }, // CreateAdditionalSwapChain
                16 => { // GetBackBuffer(bb,type,ppBackBuffer)
                    const o = self.newObj(mem, .surface8); wr(mem, a(mem, sp, 2), o);
                },
                20 => { const o = self.newObj(mem, .texture8); wr(mem, a(mem, sp, 6), o); }, // CreateTexture(...,ppTexture)
                21 => { const o = self.newObj(mem, .volumetex8); wr(mem, a(mem, sp, 7), o); }, // CreateVolumeTexture(...,pp)
                22 => { const o = self.newObj(mem, .cubetex8); wr(mem, a(mem, sp, 5), o); }, // CreateCubeTexture(...,pp)
                23 => { const o = self.newObj(mem, .vertexbuf8); wr(mem, a(mem, sp, 4), o); }, // CreateVertexBuffer(...,ppVB)
                24 => { const o = self.newObj(mem, .indexbuf8); wr(mem, a(mem, sp, 4), o); }, // CreateIndexBuffer(...,ppIB)
                25 => { const o = self.newObj(mem, .surface8); wr(mem, a(mem, sp, 5), o); }, // CreateRenderTarget(...,ppSurface)
                26 => { const o = self.newObj(mem, .surface8); wr(mem, a(mem, sp, 4), o); }, // CreateDepthStencilSurface(...,pp)
                27 => { const o = self.newObj(mem, .surface8); wr(mem, a(mem, sp, 3), o); }, // CreateImageSurface(...,pp)
                32 => { const o = self.newObj(mem, .surface8); wr(mem, a(mem, sp, 0), o); }, // GetRenderTarget(ppRT)
                33 => { const o = self.newObj(mem, .surface8); wr(mem, a(mem, sp, 0), o); }, // GetDepthStencilSurface(ppZ)
                0 => wr(mem, a(mem, sp, 1), this), // QueryInterface(riid,pvv) → si mesmo
                64 => wr(mem, a(mem, sp, 0), 1), // ValidateDevice(pNumPasses) → 1 passe
                75, 87 => wr(mem, a(mem, sp, 1), 0x0001), // CreateVertex/PixelShader(pFunc,pHandle)
                else => {},
            },
            .surface8 => switch (method) {
                9 => { // LockRect(level, *pLockedRect, *pRect, flags) — devolve 0 (sem dados)
                },
                else => {},
            },
            else => {},
        }
        return r;
    }
};

/// D3DCAPS8 plausível p/ o Madagascar (TnL HAL, texturas, blend stages).
fn fillCaps(mem: []u8, caps: u32) void {
    if (caps == 0 or @as(usize, caps) + 0xE0 > mem.len) return;
    @memset(mem[caps .. caps + 0xE0], 0);
    wr(mem, caps + 0x00, 0x05); // DeviceType: HAL=1... usamos valores plausíveis
    wr(mem, caps + 0x04, 0x0000_0004); // Caps: D3DCAPS_READ_SCANLINE etc. (T&L = 0x4? ver adiante)
    wr(mem, caps + 0x30, 4096); // MaxTextureWidth
    wr(mem, caps + 0x34, 4096); // MaxTextureHeight
    wr(mem, caps + 0x38, 1); // MaxVolumeExtent
    wr(mem, caps + 0x8C, 0xFFFF); // MaxTextureBlendStages
    wr(mem, caps + 0x90, 8); // MaxSimultaneousTextures
    wr(mem, caps + 0x14, 0x0200); // VertexProcessingCaps (T&L)
}


/// Lê u32 da memória do guest; 0 se fora.
pub fn rd(mem: []u8, a: u32) u32 {
    if (a == 0 or @as(usize, a) + 4 > mem.len) return 0;
    return std.mem.readInt(u32, mem[a..][0..4], .little);
}
pub fn wr(mem: []u8, a: u32, v: u32) void {
    if (a == 0 or @as(usize, a) + 4 > mem.len) return;
    std.mem.writeInt(u32, mem[a..][0..4], v, .little);
}
pub fn rdf(mem: []u8, a: u32) f32 {
    return @bitCast(rd(mem, a));
}
