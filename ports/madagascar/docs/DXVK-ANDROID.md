# DXVK nativo para aarch64-android

A camada gráfica do Madagascar é `D3D8 → DXVK → Vulkan`. Para o aparelho (Adreno +
Turnip) precisamos do DXVK compilado para `aarch64-linux-android`.

## Por que DXVK 2.x (e não o fork 1.9.2b)

- O fork `dxvk-native native-1.9.2b` (usado por vários ports Android) **só tem D3D9** e
  **falha ao compilar nativo aarch64** (intrínsecos x86 `__builtin_ia32_*`).
- O **DXVK upstream ≥ 2.4** tem **backend D3D8 nativo** (`libdxvk_d3d8.so`) e compila
  cross para aarch64. É a rota adotada.

## Requisitos e particularidades

1. **SDL2 cross-compilado** para aarch64 (o DXVK native precisa de uma WSI). O DXVK 2.6
   carrega o SDL2 por `dlopen("libSDL2-2.0.so.0")` e exige, em runtime,
   **`DXVK_WSI_DRIVER=SDL2`** (senão `dxvk::wsi::init()` lança `DxvkError`).
2. **Cross-file `third_party/dxvk-android-aarch64.ini`** — aponta o Meson para o NDK
   clang `aarch64-linux-android28-*`. O `target_machine.system` precisa ser `'linux'`
   (Android é Linux; o DXVK valida `platform ∈ {windows, linux}`).
3. **SDL2 cross primeiro** (script abaixo), depois o DXVK com `PKG_CONFIG_LIBDIR`
   apontando para o `sdl2.pc` cross.

## Receita

```bash
NDK=/opt/ndk/android-ndk-r28b
# 1) SDL2 aarch64
git clone --depth 1 --branch release-2.30.9 https://github.com/libsdl-org/SDL
cmake -S SDL -B SDL/build-android \
  -DCMAKE_TOOLCHAIN_FILE=$NDK/build/cmake/android.toolchain.cmake \
  -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-28 -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX=/opt/sdl2-android -DSDL_SHARED=ON -DSDL_STATIC=ON -DSDL_TESTS=OFF
cmake --build SDL/build-android -j"$(nproc)" && cmake --install SDL/build-android

# 2) DXVK 2.6 aarch64
git clone --recursive --depth 1 --branch v2.6 https://github.com/doitsujin/dxvk
cd dxvk
PKG_CONFIG_LIBDIR=/opt/sdl2-android/lib/pkgconfig \
CFLAGS=-I/opt/sdl2-android/include CXXFLAGS=-I/opt/sdl2-android/include LDFLAGS=-L/opt/sdl2-android/lib \
meson setup build-android --cross-file <repo>/third_party/dxvk-android-aarch64.ini \
  --buildtype release -Ddxvk_native_wsi=sdl2
ninja -C build-android
# → build-android/src/d3d8/libdxvk_d3d8.so.0.20600  (+ d3d9, dxgi, d3d11)
```

## Empacotamento no app

- Copiar `libdxvk_d3d8.so`, `libdxvk_d3d9.so` (+ `dxgi`, `d3d11` se necessário) e
  `libSDL2.so` para `jniLibs/arm64-v8a/` (nomes **sem versão**, pois APK não carrega
  symlinks).
- O runtime do port resolve `d3d8!Direct3DCreate8` para a lib DXVK
  (`gfx/dxvk.zig`) e usa uma janela SDL2 (`HWND` = `SDL_Window*`, como o DXVK espera).
- Driver Vulkan: **Turnip** empacotado por-app e carregado por adrenotools, ou
  `VK_ICD_FILENAMES` apontando para o `libvulkan_freedreno.so` do Termux.
- `minSdk 28` (system `libvulkan.so` + `glob()`); NDK r28+ para páginas de 16 KB.

## Estado

- **host x86_64**: D3D8 → DXVK 2.6 → Vulkan **renderiza** (ver `docs/RENDER.md`).
- **aarch64-android**: build em validação neste ambiente (sem GPU Adreno para testar
  aqui — o teste real é no aparelho, `scripts/dev-x11.sh`).
