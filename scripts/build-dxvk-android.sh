#!/usr/bin/env bash
# scripts/build-dxvk-android.sh — constrói a camada D3D8/D3D9 do DXVK para
# aarch64-linux-android. Depende do NDK e de SDL2 cross-compilado.
# NÃO faz parte do build Zig; é a camada gráfica consumida pelo runtime do port.
set -euo pipefail

NDK="${ANDROID_NDK_HOME:?defina ANDROID_NDK_HOME (ex.: /opt/ndk/android-ndk-r28b)}"
TOOLCHAIN="$NDK/toolchains/llvm/prebuilt/linux-x86_64"
API="${ANDROID_API:-28}"
DXVK_REV="${DXVK_REV:-native-1.9.2b}"
WORK="${WORK:-/tmp/dxvk-native}"

echo "[dxvk] NDK: $NDK (API $API)"

# 1) SDL2 cross (dependência da WSI native)
if [ ! -f "$WORK/sdl2-install/lib/libSDL2.so" ]; then
  echo "[dxvk] build SDL2 aarch64…"
  mkdir -p "$WORK"
  [ -d "$WORK/SDL" ] || git clone --depth 1 --branch release-2.30.9 https://github.com/libsdl-org/SDL "$WORK/SDL"
  mkdir -p "$WORK/SDL/build-android"
  cd "$WORK/SDL/build-android"
  "$TOOLCHAIN/bin/aarch64-linux-android${API}-clang" --version >/dev/null
  cmake -S .. -B . \
    -DCMAKE_TOOLCHAIN_FILE="$NDK/build/cmake/android.toolchain.cmake" \
    -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM="android-$API" \
    -DCMAKE_INSTALL_PREFIX="$WORK/sdl2-install" -DSDL_SHARED=ON -DSDL_STATIC=OFF \
    -DSDL_TESTS=OFF
  cmake --build . -j"$(nproc)" && cmake --install .
fi

# 2) DXVK native
cd "$WORK"
[ -d dxvk-native ] || git clone --recursive --depth 1 --branch "$DXVK_REV" https://github.com/Joshua-Ashton/dxvk-native
cd dxvk-native
sed -i "s#__NDK__#$NDK#g" /workspaces/lemon-native/third_party/dxvk-android-aarch64.ini || true
PKG_CONFIG_PATH="$WORK/sdl2-install/lib/pkgconfig" \
CFLAGS="-I$WORK/sdl2-install/include" \
LDFLAGS="-L$WORK/sdl2-install/lib" \
meson setup build-android \
  --cross-file /workspaces/lemon-native/third_party/dxvk-android-aarch64.ini \
  --buildtype release -Ddxvk_native_wsi=sdl2
ninja -C build-android src/d3d9/libdxvk_d3d9.so src/d3d8/libdxvk_d3d8.so

echo "[dxvk] pronto:"
ls -l build-android/src/d3d9/libdxvk_d3d9.so build-android/src/d3d8/libdxvk_d3d8.so 2>/dev/null || true
