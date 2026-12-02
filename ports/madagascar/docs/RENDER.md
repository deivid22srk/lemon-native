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

## No aparelho (Adreno/Turnip)

Mesmo binário (`aarch64`): usar `scripts/dev-x11.sh` no Termux:X11 apontando
`VK_ICD_FILENAMES` para o Turnip (`mesa-vulkan-icd-freedreno`). O fork
`dxvk-native native-1.9.2b` **não** compila nativo aarch64 (intrínsecos x86) → usar
**DXVK upstream 2.x** (também traz D3D8 nativo). Ver `docs/DECISIONS.md` D1.
