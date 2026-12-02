# Resultados dos spikes (§6.7)

Executados em **2026-12-02**, no ambiente de dev (Ubuntu 24.04 x86_64, Codespaces).
Os números de CPU/memória valem como referência; o teste definitivo de GPU/Turnip é no
aparelho (ver `scripts/dev-termux.sh`).

| # | Spike | Resultado | Evidência |
|---|---|---|---|
| 1 | Reserva de 4 GB + mapa fixo + exec de código gerado | **PASSOU** | `scripts/spikes/spike1_reserve4g.zig` → `SPIKE1: ALL PASS` |
| 2 | Carregar código em runtime (dlopen de `.so` gerado) | **PASSOU** | `scripts/spikes/spike2_dlopen.c` → `20+22=42` |
| 3 | SDL2 + Vulkan (swapchain/present) em X11 | **PASSOU** | screenshot `ports/madagascar/docs/screenshots/*-spike3-*.png` (pixel central rosa) |
| 4 | DXVK aarch64 (meson+NDK) | **PARCIAL** | cross-file pronto; falta SDL2 cross (ver `third_party/README.md`) |
| 5 | `zig build -Dtarget=aarch64-linux-android` | **PASSOU** | `file zig-out/lib/liblemon_madagascar.so` → ELF ARM aarch64 |
| 6 | Parser PE32 em Zig sobre o `Game.exe` real | **PASSOU** | entry `0x0055a0b2` = `objdump`; 8 seções |
| 7 | Mix de opcodes do `.text` (cobertura do lifter) | **MEDIDO** | x87 9.0%, SSE 0.5%, MMX 1.2% (629k instr) |

## Detalhe — Spike 1 (memória do guest)
```
PASS reserve 4GiB at 0x...0000 in 0 ms
PASS fixed RWX map at 0x705428a00000      (apesar do pedido em 0x400000)
PASS executed generated code (RWX anonymous) at fixed base
PASS mprotect RWX->RX + execute
SPIKE1: ALL PASS
```
Nota: no Linux x86_64 o mapa fixo em `0x00400000` colidiu e o SO deu outro endereço;
no **Android/aarch64** (mín. 4 GiB de VA, ASLR diferente) a reserva fixa é o caso de
teste real. A lógica RWX→RX (W^X) foi validada e é a que usaremos.

## Detalhe — Spike 3 (gráficos)
```
GPU: llvmpipe (LLVM 20.1.2, 256 bits) (driver ..., api 1.4.318)
swapchain: 960x540, 4 images, fmt 50
rendered 7153 frames OK
```
A pilha **SDL2 → Vulkan (swapchain) → X11** funciona de ponta a ponta. No aparelho o
loader aponta para o **Turnip** via `VK_ICD_FILENAMES`/adrenotools (não testável aqui).

## Detalhe — Spike 7 (opcodes)
```
.text 1867776 bytes, ~629101 instr
  base      498520  79.2%
  misc       63338  10.1%
  x87        56635   9.0%
  MMX         7487   1.2%
  SSE/SSE2    3121   0.5%
```
x87 é relevante (9%) → o lifter precisa mapear x87→`f64` desde cedo. SSE é baixo, mas
existe. Confirma as decisões do `DECISIONS.md`.
