# third_party

Dependências de terceiros com **versão fixa** e **licença registrada** (ver `NOTICE.md`).
Nenhuma é vendorizada por padrão; `scripts/build-*-android.sh` as obtêm e compilam.

| Componente | Versão pinada | Licença | Como construir |
|---|---|---|---|
| dxvk-native | `native-1.9.2b` (Joshua-Ashton) | zlib | `scripts/build-dxvk-android.sh` |
| SDL2 | 2.30.x | zlib | idem (dependência do DXVK native) |
| Mesa/Turnip | APK de driver | MIT | runtime no aparelho (não compilado aqui) |

## DXVK native — notas do build aarch64

O DXVK native **não** usa uma opção `native_sdl2`; a WSI é escolhida por
`-Ddxvk_native_wsi=sdl2` (ou `sdl3`) e requer `libSDL2` no sysroot do alvo. O
`dxvk-android-aarch64.ini` (nesta pasta) é o cross-file do Meson com o NDK r28.

Fluxo verificado até onde o ambiente de dev permite:

1. Cross-file Meson → `aarch64-linux-android28-clang`.
2. `meson setup build --cross-file dxvk-android-aarch64.ini --buildtype release -Ddxvk_native_wsi=sdl2`
3. `ninja -C build src/d3d9/libdxvk_d3d9.so src/d3d8/libdxvk_d3d8.so`

**Pré-requisito ainda não resolvido no dev-horst (x86_64 Codespaces):** `libSDL2`
cross-compilada para `aarch64-linux-android`, mais os subprojects (`Vulkan-Headers`,
`SPIRV-Headers`, `dxbc-spirv`) e `glslangValidator`. No CI (Ubuntu + NDK) isso é
montado pelo script; a validação de runtime real precisa de GPU Adreno/Turnip.

D3D8: suportado nativamente no DXVK desde a versão 2.4 (ex-`d8vk`). Se pinarmos a
`native-1.9.2b` (< 2.4), incluir o `d8vk` como wrapper D3D8→D3D9.
