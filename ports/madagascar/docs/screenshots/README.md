# Screenshots — evidência visual

Convenção: `AAAAMMDD-HHMM-descricao.png`.

- `*-spike3-*.png`: spike §6.7-3 (SDL2+Vulkan sobre Mesa lavapipe, X11).
- `*-d3d9-render.png`, `*-d3d9-lemon-*.png`, `*-d3d9-geometria.png`: prova de render
  D3D9 → DXVK → Vulkan → tela (via `scripts/render-d3d9.sh`).
- `*-d3d8-clear-animado*.png`: **prova de render pela API EXATA do Madagascar**
  (`d3d8!Direct3DCreate8`) sobre DXVK 2.6 (`libdxvk_d3d8.so`) → Vulkan. Cada captura tem
  uma cor de `Clear` diferente (animada) → frame vivo. Via `scripts/render-d3d8.sh`.
- `*-madagascar-replay*.png`: **replay FIEL do pipeline D3D8 do próprio jogo** —
  `gfx/replay_madagascar.cpp` reproduz a sequência capturada do `Game.exe`
  (`CreateDevice` 1024×768 X8R8G8B8+D24S8, os 31 `SetRenderState` reais,
  `SetTextureStageState`, VB/IB, `DrawPrimitive`, `Present`) sobre o DXVK real.
  Histograma exato: **245400 px** do triângulo + **369000 px** de fundo = 614400 =
  1024×600 (tela inteira). Ver `docs/D3D8-PIPELINE.md`.
