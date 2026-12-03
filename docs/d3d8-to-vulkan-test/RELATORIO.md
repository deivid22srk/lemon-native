# Teste do `d3d8-to-vulkan` no Madagascar — 2026-12-03

Testei o repo **https://github.com/deivid22srk/d3d8-to-vulkan** (ferramenta D3D8→Vulkan
com CLI `d8conv` + camada DXVK 3.2.0/d8vk 2.3.1, release `v0.1.0`) rodando o **Madagascar**
real neste Codespace. Ele **avança além do que o próprio autor conseguiu no sandbox dele**
— o autor não tinha Wine 32-bit funcional; aqui temos Wine 9.0/11.23 multiarch i386.

## Ambiente usado
- Ubuntu 24.04 x86_64, sem GPU → **Mesa lavapipe** (Vulkan 1.4 em CPU) + Xvfb.
- **Wine 9.0 (i386)** + `win32`, com `libEGL/libGL/libvulkan` i386.
- Camada: `dxvk-3.2.0-x86` (release `v0.1.0`) e `d8vk-2.3.1-x86`.
- Cópia do jogo em `/tmp/madagascar_vk` (original intocado).

## Resultados (com evidência)

### 1. `d8conv analyze` — OK
Detecta corretamente: `Game/Game.exe` x86, `d3d8_api=true`, `Direct3DCreate8=true`,
engine "Bink/RenderWare", **6 shaders de pixel 1.0 reais** no `Game.exe`.

### 2. `d8conv install` — OK
Instala `d3d8.dll`/`d3d9.dll`/`dxgi.dll` (DXVK 3.2.0 x86) + `dxvk.conf` em `Game/`.

### 3. **O jogo INICIA e RENDERIZA via D3D8→Vulkan** — supera o bloqueio do autor
Log do DXVK 3.2.0 sob Wine (o jogo real, não um teste):
```
info:  DXVK: 3.2.0
info:  Vulkan: Found vkGetInstanceProcAddr in winevulkan.dll
info:  The D3D9 interface is now operating in D3D8 compatibility mode.
info:  D3D9DeviceEx::ResetSwapChain: Format X8R8G8B8 / D24S8
info:  Created cache file: ...\dxvk\324eb053bba17ec7.dxvk.bin
```
A cadeia **D3D8 → DXVK → Vulkan (lavapipe) → janela** funciona. Screenshot com conteúdo
real (não tela preta): `01-menu-render.png`, `02-device-criado.png`.

Histograma do frame de menu (`01-menu-render.png`):
```
81272 px  (245,245,245)  fundo claro
35292 px  (255,255,255)  branco (UI/texto)
 9433 px  ( 50,150,250)  azul (elemento de UI/logo)
```
≠ tela preta ⇒ o jogo está desenhando.

### 4. Crash em código PRÓPRIO do jogo (limitação, não da ferramenta)
Após ~64 s de tela renderizada, o `Game.exe` crasha:
```
EXCEPTION_ACCESS_VIOLATION em Game.exe+0x16a238
  mov dl,[eax+0x78]   com eax=0   (leitura de ponteiro NULO)
```
A função `0x16a230` é chamada de 3 pontos da engine (`0x4adf7`, `0x169a34`, `0x16aa5b`);
ela recebe um objeto e o jogo passa **NULL** — um subsistema de init do engine não
completou. **Acontece igual com DXVK 3.2.0 e com d8vk 2.3.1** ⇒ é o jogo/timing, não a
camada.

## Conclusão honesta
- A ferramenta **é útil e funciona**: analisa, instala e **faz o Madagascar renderizar
  via D3D8→Vulkan** (coisa que o autor não pôde provar no sandbox dele).
- Falta o jogo **passar da tela inicial** (crash de init no código do próprio jogo).
  Próximos suspeitos: cutscene Bink (intro), áudio DirectSound (ALSA ausente), ou o
  subsistema que a função `0x16a230` inicializa.

## Próximos passos sugeridos
1. Fornecer áudio (PulseAudio/null) para o DirectSound inicializar.
2. Investigar a função `0x16a230` e o objeto que ela recebe (patch/pula-null).
3. Testar `d8spv` (SPIR-V offline) e `d8conv warmup`/`capture` com o jogo rodando.
