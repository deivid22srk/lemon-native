# Pipeline D3D8 REAL do Madagascar (capturado do próprio jogo)

**Origem:** interpretador do `Game.exe` (`zig build run-game`), com objetos COM-sombra
(`gfx/com.zig` + `gfx/shadow.zig`) que registram cada método D3D8 que o engine chama.
Reproduzir: `LEMON_DBG=1 zig build run-game -Doptimize=ReleaseFast -- "<Game.exe>" 20000000`
(saída completa em `d3d8-jogo-calls.txt`).

## Contexto

O `Game.exe` importa **só** `d3d8.dll!Direct3DCreate8` (ver `docs/IMPORTS.md`). Toda a
renderização passa pela `IDirect3D8` e pela `IDirect3DDevice8`. O interpretador agora
executa o jogo até **depois** do `CreateDevice`, então vemos a **sequência exata**:

## Sequência observada (199 chamadas)

| Fase | Chamadas | O que é |
|---|---|---|
| Enumeração de adaptador | `GetAdapterCount`, `GetAdapterModeCount`, `EnumAdapterModes`, `GetAdapterDisplayMode`, `GetAdapterIdentifier` | Escolha de modo/resolução |
| Capacidades | `GetDeviceCaps` (adaptador + device) | Verifica T&L, texturas, multiamostragem |
| Multiamostragem | `CheckDeviceMultiSampleType` ×60 | Testa MSAA por formato |
| Formatos | `CheckDeviceFormat`, `CheckDepthStencilMatch` | Valida backbuffer + z-buffer |
| **Criação** | **`CreateDevice`** | **Cria o `IDirect3DDevice8`** |
| Render targets | `GetRenderTarget`, `GetDepthStencilSurface`, `Surface8::Release` ×2 | Guarda o backbuffer atual |
| Memória GPU | `GetAvailableTextureMem` | Orçamento de texturas |
| Buffers | `CreateIndexBuffer`, `CreateVertexBuffer` | Geometria |
| Estado | `SetRenderState` ×31, `SetTextureStageState` ×74, `SetTexture` ×8 | Configura o pipeline fixo |

**Conclusão:** é o pipeline **fixo (fixed-function) do D3D8**, típico da RenderWare
(engine do Madagascar) — sem vertex/pixel shaders (nenhuma chamada a
`CreateVertexShader`/`SetVertexShader`).

## Significado para o port

1. Os métodos que o backend DXVK precisa implementar **de verdade** são um subconjunto
   pequeno e conhecido (a tabela acima), não os 97 do device.
2. O próximo passo é substituir os objetos-sombra por **ponteiros para o DXVK real**
   (o interpretador roda em host x86_64; o DXVK host é x86_64 → chamada direta,
   marshallando ponteiros do guest, que ficam em endereço baixo fixo).
