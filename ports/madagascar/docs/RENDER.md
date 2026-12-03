# Prova de render (M4)

**Objetivo:** provar que a pilha gráfica que o Madagascar usa renderiza de verdade —
do nível Direct3D até a tela, passando por DXVK e Vulkan.

## Cadeia

```
Madagascar (d3d8.dll!Direct3DCreate8)
        │  (D3D8 roda por cima de D3D9 no DXVK)
        ▼
   DXVK (dxvk-native) ── D3D9 → SPIR-V
        ▼
   Vulkan  ── aparelho: Turnip (Adreno)  |  dev: Mesa lavapipe (CPU)
        ▼
   janela SDL2 (X11 / Termux:X11)
```

## Reproduzir (dev x86_64)

```bash
# 1) dxvk-native nativo (host) com SDL2
cd /tmp/dxvk-native
meson setup build-native --buildtype release -Ddxvk_native_force=true -Ddxvk_native_wsi=sdl2
ninja -C build-native

# 2) teste de render do Lemon Native
bash scripts/build-render-test.sh          # gera /tmp/lemon-d3d9-test

# 3) roda no X11 (lavapipe) e tira screenshot
VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json \
  bash scripts/render-d3d9.sh /tmp/lemon-d3d9-test 6
```

## Evidência (histograma exato)

Exemplo do DXVK (`dxvk-native-d3d9-example`), janela 1024×600:
```
401487: (44,62,80) #2C3E50 srgb(44,62,80)   <- clear D3DCOLOR_RGBA(44,62,80)
212913: (255,255,255) white                  <- triângulo
```
`401487 + 212913 = 614400 = 1024 × 600` → **a tela inteira é o frame D3D9**.

Teste próprio (`gfx/test_d3d9_render.cpp`), 960×540:
```
518400: (215,12,154) #D70C9A   <- cor animada do Clear (960*540 = 518400)
```

Screenshots em `docs/screenshots/*-d3d9-*.png`.

## D3D8 nativo (a API EXATA do Madagascar) ✅

`d3d8!Direct3DCreate8` → `IDirect3D8::CreateDevice` → `Clear`/`BeginScene`/`EndScene`/`Present`
rodando sobre o **DXVK 2.6 nativo** (`libdxvk_d3d8.so`, que internamente usa o D3D9 em
"compatibility mode") → Vulkan → janela SDL2.

**Reproduzir:**

```bash
export DISPLAY=:99 XDG_RUNTIME_DIR=/tmp/xdg \
       VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json DXVK_WSI_DRIVER=SDL2
export LD_LIBRARY_PATH=/tmp/dxvk2-host/src/{d3d8,d3d9,dxgi,d3d11}
bash scripts/build-render-d3d8.sh
bash scripts/render-d3d8.sh /tmp/lemon-d3d8-test 3 d3d8-clear-animado
```

## Replay FIEL do pipeline do Madagascar ✅

`gfx/replay_madagascar.cpp` usa a **API D3D8 exata do jogo** e reproduz a **sequência
capturada do próprio `Game.exe`** (ver `docs/D3D8-PIPELINE.md` /
`docs/d3d8-jogo-calls.txt`) sobre o DXVK real:

```bash
bash scripts/build-replay-madagascar.sh
bash scripts/render-d3d8.sh /tmp/lemon-madagascar-replay 4 madagascar-replay
```

Comandos do jogo reproduzidos: `GetAdapterCount/GetAdapterIdentifier/GetAdapterDisplayMode/
GetAdapterModeCount/GetDeviceCaps/CheckDeviceMultiSampleType`, **`CreateDevice` com os
parâmetros reais** (1024×768 X8R8G8B8 + depth D24S8, behavior `SOFTWARE_VERTEXPROCESSING`),
`GetRenderTarget/GetDepthStencilSurface`, `CreateVertexBuffer/CreateIndexBuffer`, os
**31 `SetRenderState` reais**, `SetTextureStageState`, `DrawPrimitive`, `Present`.

**Achado (pegadinha do D3D8/DXVK):** em modo janela o DXVK **só** aceita
`FullScreen_PresentationInterval = D3DPRESENT_INTERVAL_DEFAULT` (0). Qualquer outro valor
(inclusive `D3DPRESENT_INTERVAL_IMMEDIATE = 0x80000000`) retorna
`D3DERR_INVALIDCALL (0x8876086c)` — ver `src/d3d8/d3d8_interface.cpp:133`.

**Evidência (histograma exato, Xvfb 1024×600, janela 960×540):**
```
518400: (197,7,177) #C507B1   <- clear D3DCOLOR_RGBA animado  (960*540)
 96000: black                 <- moldura do Xvfb (1024*600 - 960*540)
```
Em outra captura (t≈3s) a cor do clear muda → **frame vivo**, não buffer estático:
```
518400: (99,40,242) #6328F2
```
Screenshots em `docs/screenshots/*-d3d8-*.png`.

## No aparelho (Adreno/Turnip)

Mesmo binário (`aarch64`): usar `scripts/dev-x11.sh` no Termux:X11 apontando
`VK_ICD_FILENAMES` para o Turnip (`mesa-vulkan-icd-freedreno`). O fork
`dxvk-native native-1.9.2b` **não** compila nativo aarch64 (intrínsecos x86) → usar
**DXVK upstream 2.x** (também traz D3D8 nativo). Ver `docs/DECISIONS.md` D1.
