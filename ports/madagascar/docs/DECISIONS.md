# Decisões de engenharia — Madagascar

Formato: cada decisão tem **Contexto / Opções / Decisão / Status / Evidência**.
Status possíveis: `proposto`, `em medição`, `decidido`, `revisitar`.

---

## D1 — Camada gráfica: D3D8 via DXVK

- **Contexto:** `Game.exe` importa apenas `d3d8.dll!Direct3DCreate8`.
- **Opções:** (a) wrapper próprio D3D8→D3D9/Vulkan; (b) DXVK com backend d3d8 nativo
  (ex-`d8vk`, hoje suportado no DXVK ≥ 2.4); (c) Wine+DXVK (fora do escopo — não é nativo).
- **Decisão:** usar **DXVK/dxvk-native**. Se pinarmos o fork antigo `native-1.9.2b`
  (só tem `libdxvk_d3d9.so`), adicionar o wrapper **d8vk** (D3D8→D3D9). Com DXVK ≥ 2.4,
  o `libdxvk_d3d8.so` já cobre D3D8 direto.
- **Status:** `em medição` — **DXVK cross-compilado para aarch64 com sucesso**
  (meson+NDK r28+SDL2 cross); o fork 1.9.2b falha ao compilar nativo aarch64 por
  intrínsecos x86 (`__builtin_ia32_aor32`) → usar o **DXVK upstream 2.x** para o alvo
  Android. Host x86_64 compila e roda o exemplo D3D9 (ver `docs/SPIKE-RESULTS.md`).
- **Evidência:** `objdump` = único entry de render `Direct3DCreate8`; build dxvk-native
  `src/util/meson.build` exige `dxvk_platform` ∈ {windows, linux} → cross-file reporta
  `system='linux'` (Android é Linux).

### D1b — Como o jogo alcança o DXVK (chave: interpretador é host x86_64)

- **Contexto:** o `Game.exe` é **PE i386**. O host de dev (Codespace) é **x86_64 sem
  multilib i386** → não dá para *linkar* o jogo ao DXVK i386 (não há `libc6-dev-i386`
  nem Vulkan i386). Mas o interpretador roda o código i386 **dentro** de um processo
  x86_64 de 32 bits lógicos.
- **Decisão:** os ponteiros do guest (32 bits) são **endereços baixos** válidos no
  processo host. Então os **objetos COM-sombra** (`gfx/com.zig`+`gfx/shadow.zig`)
  interceptam cada método D3D8 e podem ser trocados por chamadas ao **DXVK x86_64
  real** carregado no mesmo processo (`gfx/dxvk.zig`, `dlopen("libdxvk_d3d8.so")`).
  A memória do guest (4 GB mapeados no início) é acessível ao DXVK como ponteiros
  normais → sem marshalling de dados, só de vtables.
- **Alternativa descartada:** emulação x86 (wine/box86) para rodar um `Game.exe`
  i386 contra DXVK i386 — viola o DECISIONS D9 (sem emulação de SO).
- **Status:** `em medição` — capturamos 199 chamadas D3D8 reais do jogo e o replay
  fiel (`gfx/replay_madagascar.cpp`) renderiza sobre o DXVK real. Falta trocar os
  thunks-sombra pela chamada direta ao DXVK dentro do interpretador.
- **Evidência:** `docs/d3d8-jogo-calls.txt`, `docs/D3D8-PIPELINE.md`,
  `docs/screenshots/*-madagascar-replay*.png`.

## D2 — Áudio: DirectSound → SDL

- **Contexto:** imports `DSOUND.dll` + `binkw32.dll` (`_BinkOpenDirectSound@4`) + `.rws`.
- **Decisão:** shim de DirectSound mapeando para **SDL audio** (mesmo código X11/Android).
- **Status:** `proposto`.

## D3 — Vídeo/cutscenes: Bink

- **Contexto:** `binkw32.dll` é o decodificador Bink, proprietário.
- **Opções:** (a) shim que implementa a API pública de `binkw32.dll` (`BinkOpen`,
  `BinkDoFrame`, `BinkCopyToBuffer`, `BinkNextFrame`...) decodificando Bink por
  biblioteca permissiva/livre (ex.: `libbink`/`ffmpeg` se houver decodificador);
  (b) converter cutscenes offline para um formato suportado (exige ferramentas
  externas — pode ser impraticável legalmente/tamanho); (c) stub que pula o vídeo
  (jogo continua, cutscene some).
- **Decisão provisória:** (a) se houver decodificador livre; senão (c) como
  fallback, e reportar.
- **Status:** `proposto` (depende de spike de codec).

## D4 — Compilação no aparelho: Opção A vs B

- **Contexto:** o usuário quer o build **no celular**.
- **Opções:** **A** = emitir Zig/C e compilar no aparelho com toolchain embutido
  (legível, depurável, mais lento/pesado). **B** = emitir ARM64 direto (AOT) no app
  (rápido, menor, mais trabalho).
- **Decisão inicial:** IR comum com **dois backends** `emit_zig` e `emit_arm64`.
  Começar por **A** para validar a lógica (roda também no Termux/X11 desta máquina de
  dev), migrar para **B** em produção.
- **Status:** `proposto` (medir tempo/tamanho do toolchain embutido, §6.7-3).

## D5 — Memória do guest: reserva de 4 GB com base fixa

- **Contexto:** guest 32-bit; acessar `[base + reg32]` em 1 instrução ARM64 facilita o
  backend.
- **Decisão:** reservar região de 4 GB `PROT_NONE` no início e mapear o PE no
  endereço preferido (`0x00400000`).
- **Status:** `em medição` (spike §6.7-1; validar no Android e no Linux x86 desta máquina).

## D6 — Execução de código gerado (W^X)

- **Contexto:** Android moderno restringe memória executável.
- **Plano:** gerar `.so` em `files/`, marcar RO, `dlopen`; e/ou `mmap(PROT_EXEC)` via
  memfd/jit. Medir o que funciona no `targetSdk` alvo.
- **Status:** `em medição` (spike §6.7-2).

## D7 — Driver Vulkan: Turnip (selecionável)

- **Decisão:** **Turnip** (Mesa freedreno Vulkan) como recomendação, mas driver
  **selecionável** no app (e no Termux:X11 via `VK_ICD_FILENAMES`).
- **Status:** `proposto`.

## D8 — Shell Android: Kotlin + Compose

- **Contexto:** UI, seletor de pasta SAF/All-files, fila de build, notificações.
- **Decisão:** Kotlin + Jetpack Compose falando com o core em Zig por JNI. Justificativa:
  integrar SAF e ciclo de vida Android sem reinventar.
- **Status:** `proposto`.

## D9 — Rejeição explícita: não usar Wine/emulação de SO

- **Decisão:** o objetivo é **recompilação estática nativa**; Wine/Box86 não entram.
  Interpretador x86 só como *fallback* de cobertura do lifter (trap+log).
- **Status:** `decidido`.

---

## Nota de ambiente (2026-12-02)

O ambiente onde o agente roda é **Ubuntu 24.04 x86_64 (GitHub Codespaces)**, **não** é o
Termux do celular — ver `STATUS.md`. Consequências:

- Não há GPU Adreno nem power VR aqui → Turnip **não** é testável nesta máquina.
- Os spikes de **CPU/lifter/PE/memória/exec** rodam aqui em x86_64 (e a lógica de
  reserva de 4 GB / W^X é representativa, embora não idêntica ao bionic).
- Gráficos podem ser exercitados via **Mesa lavapipe** (Vulkan em CPU) + **Xvfb**, para
  validar a *integração* DXVK→Vulkan→tela sem GPU.
- O teste real em Adreno/Turnip exige rodar o mesmo APA no **Termux:X11 do aparelho**.
  Os scripts em `scripts/` são escritos para funcionar nos dois.
