# NOTICE — terceiros

O Lemon Native é distribuído sob **GPL-3.0-or-later** (ver `LICENSE`). Seu código é
original (Zig + Kotlin), salvo onde indicado abaixo.

Nenhum código-fonte, executável ou asset de qualquer jogo é incluído neste repositório.

## Dependências de terceiros

| Projeto | Licença | Uso | Status |
|---|---|---|---|
| [dxvk-native](https://github.com/doitsujin/dxvk) | zlib/libpng (DXVK) | Camada D3D8/9/10/11 → Vulkan | a integrar (`third_party/`) |
| [SDL2/SDL3](https://github.com/libsdl-org/SDL) | zlib | Janela, input, áudio | a integrar |
| [Zydis](https://github.com/zyantific/zydis) | MIT | Decodificador x86 (opcional) | a avaliar |
| [Zig](https://ziglang.org/) | MIT | Toolchain | build |
| Mesa / Turnip | MIT | Driver Vulkan (Turnip) no Android | runtime, do aparelho |

## Código de terceiros embutido

| Arquivo | Origem | Licença |
|---|---|---|
| `ports/madagascar/gfx/shaders.h` | `dxvk/tests/native/test_native_d3d9.cpp` | zlib (DXVK) |
| `ports/madagascar/gfx/test_d3d9_render.cpp` | derivado do mesmo exemplo | zlib (DXVK) |

## Inspiração (sem reaproveitamento de código)

O fluxo do launcher (configuração → pasta do jogo → build no aparelho → jogar) foi
inspirado na organização de [peanuts-native](https://github.com/igawa6/peanuts-native)
(GPL-3.0-or-later). **Nenhum trecho de código foi copiado**; o Lemon Native foi
escrito do zero. Se algum trecho for reaproveitado no futuro, a atribuição será
registrada aqui e a licença compatível mantida.
