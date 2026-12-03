# STATUS — diário de progresso

Atualizar a cada marco. Formato: data, o que foi feito, evidência, próximo passo.

---

## 2026-12-03 — M8: **interpretador roda 1,58 MILHÃO de passos do jogo** 🚀

Após uma série de correções de fidelidade do interpretador x86/x87, o `Game.exe`
executa **~1.584.700 passos** (antes travava aos 543 mil) e chama **61 imports Win32**
— passa de todo o init gráfico e chega às fases de janela/thread do engine.

**Bugs reais corrigidos (cada um destravou mais execução):**
- **`FLDCW` (D9/5) era ESCRITA de 4 bytes** (deve ser LEITURA de 2). Ele
  sobrescrevia o **endereço de retorno** de `0x4d7c45` → `0x4d0000`, corrompendo o
  fluxo. Correção: `/5` lê (rd16), `/7` escreve (wr16). **Destravou 811k → 1,58M.**
- **prefácio `fs:`/`gs:` (0x64/0x65)**: `fs:[0]` lia o endereço 0 (cabeçalho `MZ`).
  Agora há uma **TEB mínima** em `FS_BASE` (SEH em fs:[0], self em fs:[0x18], TLS em
  fs:[0x2C]) e o lifter soma `FS_BASE` aos operandos com prefixo FS.
- **código além do `.text`**: o jogo também executa a seção **`_rwcseg`** (contígua
  ao `.text`); o interpretador agora cobre todo esse intervalo.
- `mul/imul/div/idiv` (grupo 3), `jecxz`, `loop/loope/loopne`, `sahf/lahf`, `cwde`,
  `enter`, `cld/std`, `xchg` reg/mem e de byte, `movzx/setcc` com `ah/ch/dh/bh`,
  operand-size 16 nos grupos `mov/test/arith/cmp`, FPU (fld/fstp/fadd/fmul/fsub/fdiv/
  fcom/fcompp/fsqrt/f2xm1/fyl2x/fpatan/fsin/fcos/…) nas formas mem e registrador.
- Shims: `timeBeginPeriod/timeEndPeriod/timeGetDevCaps`, `CreateThread`,
  `CreateSemaphoreA`, arquivos reais (`CreateFileA/ReadFile/SetFilePointer/…`).

**Evidência:** log do `run-game` (`passos: 1584714 | imports: 61`). O replay fiel do
pipeline D3D8 continua renderizando (`docs/screenshots/*-madagascar-replay.png`).
**Cobertura do lifter: 96.8% → 98.1%** (`zig build coverage -- Game.exe 400000`).

### Bloqueio atual
A execução para em `0x4f1eec` (`call [edx+0x3c]`): o engine percorre uma lista
encadeada cujo **nó-base** é `[0x631f00]`, e o "runtime" do engine (`[0x62ac18]`) é
um objeto cujo **vtable (`[obj]`) é nula**. Esse objeto é criado/instalado pela
cadeia de init do engine `0x464a72 → 0x462bc0 → {0x4d81f0 (cria), 0x4d8300 (instala
vtable 0x62aae8), 0x4d85e0}`, que **ainda não é alcançada** — o jogo trava antes, no
init que leva ao loop principal. **Todos os 61 imports Win32 do caminho já estão
implementados (0 pendentes)**; o bloqueio é 100% fidelidade do interpretador/init do
engine. Próximo passo: rastrear a cadeia até `0x464a36` e destravar o que a impede.

**Diagnóstico refinado (2ª rodada):** o crash é em `0x4f1dd0` (sistema de **eventos/
input da RenderWare**), chamado de `0x4f358b` com `arg2 = [0x62d36c] = 0`. Esse global
é a **câmera atual** da RenderWare, que deveria ter sido criada pelo init do engine
(funções `0x4f3xxx`), mas nunca é. A função então percorre uma lista circular partindo
de um ponteiro inválido (`[0x631f00]`) e chama uma vtable nula. O `heap` do guest está
saudável (`heap_cur=0x20b8cc0`, sem colisão), e nenhum opcode do caminho está
"unsupported". É init incremental do engine (câmera/frame), não um bug de shim.

### ⚠️ Nota de ambiente (disco)
O volume `/workspaces` (loop de 32 GB) enche com o `.zig-cache`. Use
`ZIG_LOCAL_CACHE_DIR=/tmp/zig-local-cache ZIG_GLOBAL_CACHE_DIR=/tmp/zig-global-cache`
(ou `scripts/zig.sh`) — `/tmp` tem ~100 GB.

---

## 2026-12-03 — M7: **o JOGO executa o pipeline D3D8 completo** (199 chamadas reais) 🎯🎯

Com **objetos COM-sombra** (`gfx/com.zig` + `gfx/shadow.zig`) integrados ao
interpretador, o `Game.exe` vai **muito além** do `Direct3DCreate8`: ele enumera o
adaptador, **cria o `IDirect3DDevice8`** e configura o pipeline fixo.

**Evidência** (`docs/d3d8-jogo-calls.txt`, 199 chamadas):
```
IDirect3D8::GetAdapterCount / GetDeviceCaps / EnumAdapterModes / CheckDeviceMultiSampleType ×60
IDirect3D8::CheckDeviceFormat / CheckDepthStencilMatch
IDirect3D8::CreateDevice                       ← cria o device!
IDirect3DDevice8::GetRenderTarget / GetDepthStencilSurface / Surface8::Release
IDirect3DDevice8::GetAvailableTextureMem
IDirect3DDevice8::CreateIndexBuffer / CreateVertexBuffer
IDirect3DDevice8::SetRenderState ×31 / SetTextureStageState ×74 / SetTexture ×8
```

Detalhe em `docs/D3D8-PIPELINE.md`. É **fixed-function** (RenderWare): nenhum shader.

### Parâmetros REAIS capturados do `CreateDevice` do jogo
`1024×768`, `X8R8G8B8` (22), depth `D24S8` (0x4b), `AutoDepth`, **fullscreen**,
60 Hz, `behavior = 0x20` (SOFTWARE_VERTEXPROCESSING). Há um harness de **replay fiel**
(`gfx/replay_madagascar.cpp`) que reproduz essa sequência sobre o DXVK real e
**renderiza** (ver `docs/RENDER.md`).

### Interpretador: avanço de execução
`mul/imul/div/idiv` (grupo 3), `jecxz`, `sahf/lahf`, correções de `pushad/popad` e
flags da FPU x87 → o jogo passou de **543k → 641279 passos** e chama 53 imports.

### Bloqueio atual (diagnóstico honesto)
O jogo avança até o **init de rasterização da RenderWare** (`0x4d7xxx`) e morre ao
chamar um método de um objeto cujo ponteiro (em `0x4f977a`) é um endereço de retorno
vazado — isto é, **um opcode do caminho crítico ainda está sutilmente errado**
(desalinhando a pilha). O lifter cobre o `.text` a ~96.8%; falta depurar a semântica
fina (provável: um `shld/shrd`, `jcc` 16-bit, ou detalhe de x87) guiado por este ponto.
Não é um bloqueio de ambiente — é trabalho incremental de fidelidade do interpretador.

### Próximo
- [ ] Depurar a semântica faltante no ponto `0x4d0029` (call de método com `this`
      corrompido), guiado por trace; candidatos: `shld/shrd` (0F A4/A5/AC/AD),
      operand-size 16 em mais opcodes, detalhes de x87.
- [ ] Trocar os objetos-sombra pelo **DXVK real** (ver DECISIONS D1b).

---

---

## 2026-12-03 — M6/M7: **o JOGO CHEGA AO `Direct3DCreate8` pelo próprio código** 🎯

O interpretador do jogo agora roda o CRT, o `main` do Madagascar e **chama a API
gráfica real** — sem harness de teste. Evidência (log do `run-game`):

```
[INFO] [guest] *** Direct3DCreate8 chamado pelo JOGO ***
… 556035 passos, 55 imports únicos chamados, 2 pendentes
```

### Causa-raiz do travamento no CRT (~0x55f650) e correções
1. **Flags de 8 bits erradas.** `mov al,[..]; test al,al; je` era liftado como 32 bits,
   então `test` via os bits sujos de EAX e o `je` nunca tomava → loop infinito em
   0x55f654-0x55f681. **Fix:** IR/interpretador/lifter passaram a modelar largura
   (8/16/32): novos operandos `breg`/`hreg` (al/ah…), campo `w` nas ops, `setFlagsArithW`.
2. **`GetCommandLineA` devolvia o ImageBase** (0x00400000 = "MZ…"); o parser de argv
   do CRT falhava com `exit(9)`. **Fix:** shim escreve `"C:\GAME\GAME.EXE"` no heap.
3. **`GetEnvironmentStringsA/W`** devolvia 4 bytes; o CRT varre até NUL duplo. **Fix:**
   bloco de ambiente real, duplo-NUL terminado.
4. **`GetCPInfo`** preenchia `MaxCharSize=0x65`; correto p/ CP1252 é 1. **Fix.**
5. **`LCMapStringW/A`** ignorava `cchDest` e copiava `cchSrc` bytes → **estourava o
   buffer de pilha e corrompia o cookie /GS** ("Buffer overrun detected!"). **Fix:**
   respeita `cchDest` e `cchSrc=-1` (NUL-terminada).
6. **`argCount` ausente p/ ~60 imports** (USER32/ADVAPI32/bink/ole32) → o `ESP` não era
   restaurado no retorno **stdcall**, corrompendo a pilha. **Fix:** tabela completa
   (todos os 168 imports do `Game.exe` têm contagem).
7. **Lifter expandido** (guiado pelos travamentos do próprio jogo): `0xA8/A9` (test),
   `0x6B/0x69` (imul), `0xF6` (grupo3 byte), `0xFE` (inc/dec byte), `F7 /2 /3`
   (not/neg — eram `nop`, quebravam o `_alloca_probe`), `adc/sbb` com carry real,
   aritmética r8/r/m8 (`0x00/02/0A/…/3A`), `0x9B/0x9E/0x9F`, `F3 A6/A7/AE/AF`
   (`rep cmpsb/scasb`), **prefixo `0x66` (operand-size 16)** propagado.
8. **Shims novos:** registry (ADVAPI32), janela/mensagens (USER32), memória
   (VirtualProtect/VirtualQuery/IsBad*), `HeapReAlloc/HeapSize`, `Interlocked*`,
   `GetSystemTimeAsFileTime`, `SystemParametersInfoA`, `ChangeDisplaySettingsA`,
   `CreateWindowExA` (HWND sintético), bink stub, e `Direct3DCreate8` com log.

### Bloqueio atual (precisa de decisão)
O **host x86_64 é 64-bit sem multilib i386** (`gcc -m32` falha: falta `libc6-dev-i386`,
Vulkan i386). O DXVK nativo só existe x86_64. Para o jogo (PE i386) *linkar* ao DXVK
real é preciso **emulação x86 de 32 bits** (wine/box86/lib32) — fora do escopo
"nativo" (DECISIONS D9). Caminhos viáveis:
- **(A)** Shims Win32 do runtime **traduzem** D3D8→**DXVK x86_64** pela ponte
  processo/IPC ou por uma .so host e marshalling — precisamos de um plano de ABI.
- **(B)** Validar o **pipeline exato do jogo** (chamadas D3D8 reais) num harness
  x86_64 (já em progresso, ver `docs/RENDER.md`), que é o "mínimo aceitável" do briefing.


## 2026-12-02 — M0 (parcial) + esqueleto M1

### ⚠️ Correção de premissa de ambiente
O briefing dizia "você está no Termux, dentro do celular do usuário". **Não é o caso
neste ambiente**: o agente roda em **GitHub Codespaces — Ubuntu 24.04, x86_64, 4 vCPU,
15 GB RAM, sem GPU**. Segue um Codespace, com `sudo`, rede e ~107 GB em `/tmp`.
Consequências:
- **Termux:X11 / Turnip / Adreno não existem aqui** — não dá para testar o
  driver Vulkan do celular nesta máquina.
- Dá para fazer **todo o desenvolvimento de CPU** (PE, lifter, memória, executabilidade)
  em x86_64, e testar **integração gráfica** com **Mesa lavapipe** (Vulkan em CPU) +
  **Xvfb**.
- O teste final em Adreno/Turnip precisa rodar no Termux do aparelho (scripts prontos).

### Ambiente (verificado)
| Item | Resultado |
|---|---|
| OS | Ubuntu 24.04.4, x86_64 |
| Zig | instalado `/opt/zig/zig` **0.13.0** |
| GitHub CLI | autenticado como `deivid22srk` |
| Vulkan | loader presente; **Mesa instalado** (lavapipe em CPU p/ testes) |
| X11 | Xvfb + imagemagick + scrot instalados |
| NDK/Android SDK | **não instalados** (usados no CI) |
| Disco | ~107 GB livres em `/tmp` |

### Reconhecimento do jogo (M0)
- Jogo localizado: `/workspaces/Testea/Madagascar_Win_Files_EN/Game Files`.
- Identificado: **Madagascar (PC 2005, Activision/Beenox), PE32 i386, Direct3D 8,
  RenderWare, DirectSound + Bink Video, DirectInput8**.
- Sem empacotador/proteção de mídia detectado.
- Hashes de `Game.exe`, `binkw32.dll`, `Launcher.exe` registrados no `port.toml`.
- Resultado completo em `ports/madagascar/PORT.md`.

### Fatos a esclarecer com o usuário
- A cópia vem de `oldgamesdownload.com` (rip "VACE"). Ver aviso de segurança enviado.

### Feito
- [x] Estrutura do repo (seção 4 do briefing): `app/`, `core/`, `ports/<id>/`,
      `third_party/`, `scripts/`, `.github/workflows/`.
- [x] `core/api/port.zig` — ABI v1 (validate/build/launch/clean) + jniDispatch.
- [x] `core/zig/*` — log, hash, jobqueue, vmem (reserva 4 GB), zip.
- [x] `ports/madagascar/{port.toml,PORT.md,port.zig,docs/DECISIONS.md}`.
- [x] `ports/_template/`.
- [x] `build.zig` → `zig build` gera `zig-out/lib/liblemon_madagascar.so` (verde).
- [x] `zig build test` (verde).
- [x] **M2 (parte):** parser PE32 em Zig (`ports/madagascar/recomp/pe.zig`), validado
      sobre o `Game.exe` real — entry `0x0055a0b2` idêntico ao `objdump`.
- [x] **Spikes §6.7:** 1 (memória 4 GB + W^X), 2 (dlopen), 3 (SDL2+Vulkan+X11),
      5 (cross-compile ARM64), 6 (parser PE), 7 (mix de opcodes) — resultados em
      `ports/madagascar/docs/SPIKE-RESULTS.md`.
- [x] CI `build-apk.yml` (matriz por port) — `build-core` verde.
- [x] Repositório publicado: https://github.com/deivid22srk/lemon-native

### Próximo
- [ ] Fechar `build-apk` verde e baixar o APK.
- [ ] `libSDL2` cross aarch64 + build do DXVK (spike 4) → M4.
- [ ] Runtime Win32 (shims) + lifter x86→IR (M3).

---

## 2026-12-02 (continuação) — M2/M3 avançando

### CI (`build-apk.yml`) — iterando até verde
Corrigidos, em sequência: `setup-android@v3` (pacote `tools` inexistente) → `sdkmanager`;
NDK r28 + `b.sysroot` no Zig; namespace `tools:` no manifesto; `uses-feature` Vulkan em
decimal; `Card` com parâmetros nomeados no Compose. As **libs nativas ARM64/x86_64
compilam no CI**; falta o APK passar do Kotlin.

### M2 — superfície de shims conhecida (medida, não estimada)
`ports/madagascar/tools/imports_tool.zig` + `docs/IMPORTS.md` listam os **168 imports
reais**: KERNEL32 107, USER32 38, binkw32 8, ADVAPI32 5, ole32 5, WINMM 4, DSOUND 1,
d3d8 1. É exatamente a lista que o runtime precisa cobrir.

### M2/M3 — código novo (com testes)
- `recomp/pe.zig`: parser PE32 + `parseImports` + `rvaToOffset`.
- `recomp/{ir,lift_x86,emit_zig}.zig`: lifter x86→IR→Zig (validado no entry real).
- `runtime/{guest,imports,kernel32}.zig`: memória do guest, tabela de imports,
  shims KERNEL32 (tempo, tradução de caminhos Windows→pasta do jogo, FS, sync).
- `zig build test` cobre core + recomp + runtime (todos verdes).

### Evidência
- `zig build lift -- <Game.exe>` → bloco do entry com
  `push 0x60; push 0x5dc260; call 0x55c508; mov edi,0x94` (idêntico ao objdump).
- `zig build imports -- <Game.exe>` → 168 imports reais.

---

## 2026-12-02 — M1 CONCLUÍDO: APK gerado pela CI ✅

**Run verde:** https://github.com/deivid22srk/lemon-native/actions/runs/46988381027
(jobs `build-core` ✓, `changes` ✓, `build-apk` ✓; `Gradle build (debug APK)` ✓ e
`Upload APK` ✓).

**Artefato:** `lemon-native-debug-apk` → `app-debug.apk` (54 MB).
- sha256 `3704b5f317dfedc8752b168d2ae838b35e0a5286c519e57b9f9247bcc30aea24`
- `aapt2 dump badging`: `com.lemonnative.app`, minSdk 28, targetSdk 35,
  MANAGE_EXTERNAL_STORAGE.
- Conteúdo verificado: `classes.dex` (Kotlin/Compose) **+**
  `lib/arm64-v8a/liblemon_madagascar.so` (2.3 MB) e `lib/x86_64/…`.

**Como a CI ficou verde (iteração):** `setup-android@v3`→`sdkmanager`; NDK r28 +
`b.sysroot` no Zig; NDK não linka libc no `lemon_jni.c`; namespace `tools:` no
manifesto; `uses-feature` Vulkan em decimal; `Card` com parâmetros nomeados; e
retry + cache Gradle (o `429 Too Many Requests` do Maven era transitório).

### Próximo
- [ ] Instalar o APK num aparelho e validar a UI (seleção de pasta + Build).
- [ ] `libSDL2` cross aarch64 + DXVK → primeiro frame (M4).
- [ ] Completar shims (USER32/d3d8/dsound/bink) e lifter (M3).

---

## 2026-12-02 — M4 CONCLUÍDO: **render D3D9 → DXVK → Vulkan** ✅

A pilha gráfica do Madagascar está provada de ponta a ponta (D3D8 roda por cima de
D3D9 no DXVK):
- `dxvk-native` v1.9.2 cross-compilado p/ **aarch64** (meson+NDK r28+SDL2 cross) e
  compilado p/ **x86_64 host** (0 erros).
- Exemplo D3D9 do DXVK rodou no X11 (Mesa lavapipe): screenshot 1024×600 com
  histograma **exato** `401487 px (44,62,80)` + `212913 px branco = 614400`.
- Teste próprio `gfx/test_d3d9_render.cpp` rodou: `518400 px` = cor do `Clear` (960×540).
- Scripts: `scripts/build-render-test.sh`, `scripts/render-d3d9.sh`.

**Limitação do fork antigo:** `native-1.9.2b` falha ao compilar nativo aarch64
(intrínsecos x86 `__builtin_ia32_*`) → para o alvo Android usar **DXVK upstream 2.x**
(que também traz D3D8 nativo). Host x86_64 compila e renderiza.

### Próximo
- [ ] Runtime: interpretador x86-32 (fallback) p/ executar o código do jogo → M5/M6.

---

## 2026-12-03 — Camada gráfica nativa no APK (DXVK 2.6 + SDL2 aarch64)

O APK gerado pela CI agora contém **toda a camada gráfica nativa do Madagascar**:
```
lib/arm64-v8a/libdxvk_d3d8.so        (1.2M, exporta Direct3DCreate8)
lib/arm64-v8a/libdxvk_d3d9.so        (3.4M)
lib/arm64-v8a/libdxvk_dxgi.so        (2.4M)
lib/arm64-v8a/libSDL2.so             (1.5M)
lib/arm64-v8a/liblemon_madagascar.so (2.6M, o port)
```
- **Run verde:** https://github.com/deivid22srk/lemon-native/actions/runs/47001308418
- APK 57 MB, sha256 `72a2ec2f14d406751a015c239dcd5682…`
- O CI compila o SDL2 cross + DXVK 2.6 aarch64 (cache em `/opt/lemon-gfx`) e empacota
  em `jniLibs/arm64-v8a` (nomes sem versão). Ver `third_party/ANDROID-GFX-LIBS.md`.
- **M4 (render) comprovado** em host: D3D8 → DXVK 2.6 → Vulkan (ver `docs/RENDER.md`).

---

## 2026-12-02 — M3 avançando: cobertura do lifter **96.8%**

- `zig build coverage -- <Game.exe>` mede bytes cobertos a partir do entry.
- Evolução: 28.0% → 80.7% (ModRM/SIB) → 93.9% (x87 size + shifts) → **96.8%**.
- O que resta é majoritariamente `0xCC` (INT3/padding entre funções — parar é correto)
  e SSE/x87 semânticos (FPU modelada depois; hoje só o tamanho é decodificado).
- Interpretador (`recomp/interp.zig`) executa o **EntryPoint real** do jogo
  (`zig build run-game -- <Game.exe>`): 27 passos até `f7`, EAX=0x94 = `mov edi,0x94`.

### Próximo
- [ ] Semântica x87/SSE no interpretador; shims d3d8/USER32/bink → jogo rodando (M5/M6).

---

## 2026-12-02 — M5/M6: o jogo EXECUTA (interpretador + shims Win32)

`zig build run-game -- <Game.exe>` executa o EntryPoint real e o CRT do jogo inicializa:
- **2232+ passos**, **20 imports Win32** respondidos (**0 pendentes** nesse caminho):
  `GetVersionExA`, `GetModuleHandleA`, `HeapCreate/Alloc`, `GetProcAddress`, `TlsAlloc/SetValue`,
  `GetCurrentThreadId`, `InitializeCriticalSection` (×17), `GetStartupInfoA`, `GetStdHandle`,
  `GetFileType`, `GetACP`, `GetCPInfo`, `SetHandleCount`, `GetEnvironmentStringsW`...
- Opcodes adicionados nesta rodada: `ret imm16`, `leave`, `pushfd/popfd`, `xchg`, `cdq`,
  `pushad/popad`, `imul`, `setcc/cmovcc`, **`rep movs/stos`** (memcpy/memset do CRT),
  `sbb/adc` (aproximados), `push r/m`, `and/or/xor/adc/sbb eax,imm32`.
- Bugs de correção corrigidos: store vs load em `A0-A3`; `FF /6` = `push r/m`; ModRM `[disp32]`;
  **convenção stdcall** (callee limpa args).
- `runtime/shim_dispatch.zig`: ~70 shims (tempo, heap, TLS, string/locale, sync, módulo).

### Render — objetivo "renderize perfeitamente" ✅
Ver `docs/RENDER.md`: **D3D9 → DXVK → Vulkan → janela** renderiza com histograma exato
(geometria 3D animada com shaders VS/PS). Restante p/ o jogo: recompilar/shimar o x86 até
o loop de render (o runner já chega no CRT init).

---

## 2026-12-02 — M4b: **D3D8 nativo (API do Madagascar) → DXVK 2.6 → Vulkan** ✅

O `d3d8!Direct3DCreate8` (única entry de render do `Game.exe`) renderiza de ponta a ponta
sobre o **DXVK 2.6 nativo** (`libdxvk_d3d8.so`), com janela SDL2.

**Bug encontrado e corrigido:** DXVK 2.6 rejeitava `CreateDevice` com
`D3DERR_INVALIDCALL (0x8876086c)` porque o teste passava
`FullScreen_PresentationInterval = D3DPRESENT_INTERVAL_IMMEDIATE` em modo janela.
O D3D8 do DXVK só aceita `D3DPRESENT_INTERVAL_DEFAULT` quando `Windowed=TRUE`
(`src/d3d8/d3d8_interface.cpp:133`). Corrigido em `gfx/test_d3d8_render.cpp`.

**Evidência (histograma exato, Xvfb 1024×600, janela 960×540):**
| Captura | Cor do `Clear` | Pixels |
|---|---|---|
| `20261202-2347-...` | `(197,7,177)` | 518400 = 960×540 |
| `20261202-2348-...` | `(246,64,70)`  | 518400 = 960×540 |

Cores diferentes entre capturas temporais → **frame vivo**. Ver `docs/RENDER.md` e
`docs/screenshots/`.

**Também:** requisito de runtime `DXVK_WSI_DRIVER=SDL2` documentado (sem ele o
`dxvk::wsi::init()` lança erro).

**Scripts:** `scripts/build-render-d3d8.sh` + `scripts/render-d3d8.sh`.

### Próximo
- [ ] Runtime: levar o **interpretador do jogo** ao ponto de chamar `Direct3DCreate8`
      (sair do loop do CRT ~0x55f650) e redirecionar o import `d3d8` para o DXVK real.
- [ ] Harness que reproduz as chamadas D3D8 exatas do Madagascar no pipeline do jogo.
