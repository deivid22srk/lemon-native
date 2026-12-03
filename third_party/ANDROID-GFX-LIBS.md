# Camada gráfica nativa para Android (aarch64)

Libs produzidas por `scripts/build-dxvk-android.sh` (DXVK 2.6) + SDL2 cross,
empacotadas por `scripts/package-android-gfx.sh`. **Não versionadas** (build artifacts,
ver `.gitignore`) — o CI/aparelho as reconstrói.

| Lib | Versão | Licença | Tamanho (stripped) | sha256 |
|---|---|---|---|---|
| libdxvk_d3d8.so | DXVK 2.6 | zlib | 1.2M | `71c7bb12d15734795e1b08fcfa97296c16d2bda2cec804a38054adfaf565e0ba` |
| libdxvk_d3d9.so | DXVK 2.6 | zlib | 3.2M | `393a58d61e3ffd64c21922d3a546d0551752b382694992e1096eb2877d6afcc1` |
| libdxvk_dxgi.so | DXVK 2.6 | zlib | 2.3M | `0937a2469e31024f3534a3972e3cb63cefd3ae349610a27c798a1738d3480ea2` |
| libdxvk_d3d11.so | DXVK 2.6 | zlib | 3.7M | `5658f4ef74bb5b9dc96afa0b96969d6a067e983b8190dc3a99906bd6bd8b70dd` |
| libSDL2.so | 2.30.9 | zlib | 1.5M | `60e7d497e7234fce36726eef98bb94cd09e327371127bdce12b1d2ce9cc04254` |

Arquitetura: **ARM aarch64** (ELF 64-bit, dynamic). Confirmado com `file`:
```
libdxvk_d3d8.so: ELF 64-bit LSB shared object, ARM aarch64 ...
```
Exports verificados (`nm -D`): `Direct3DCreate8`, `Direct3DCreate9/9Ex`.

## No app

`scripts/package-android-gfx.sh` copia para `app/app/src/main/jniLibs/arm64-v8a/`
(nomes sem versão). O runtime do port resolve `d3d8!Direct3DCreate8` carregando
`libdxvk_d3d8.so` (`ports/madagascar/gfx/dxvk.zig`).

## Driver Vulkan no aparelho

- Turnip: `VK_ICD_FILENAMES=$PREFIX/share/vulkan/icd.d/freedreno_icd.aarch64.json`
  (Termux) ou adrenotools no app.
- `DXVK_WSI_DRIVER=SDL2` é **obrigatório** no runtime (descoberto em teste).
