#!/usr/bin/env bash
# scripts/build-render-test.sh — constrói o teste de render D3D9 do Lemon Native
# contra o dxvk-native (camada D3D9->Vulkan). Requer o dxvk-native já buildado
# (ver third_party/README.md e scripts/build-dxvk-android.sh).
#
# Uso: DXVK_BUILD=<build dir> scripts/build-render-test.sh
set -euo pipefail
DXVK_BUILD="${DXVK_BUILD:-/tmp/dxvk-native/build-native}"
DXVK_SRC="${DXVK_SRC:-/tmp/dxvk-native}"
OUT="${OUT:-/tmp/lemon-d3d9-test}"

INC_DIRECTX="$DXVK_SRC/include/native/directx"
INC_WINDOWS="$DXVK_SRC/include/native/windows"
INC_NATIVE="$DXVK_SRC/include/native"
LIB_DIR="$DXVK_BUILD/src/d3d9"

echo "[render] compilando teste D3D9 contra $LIB_DIR/libdxvk_d3d9.so"
g++ -O2 -std=c++17 \
  ports/madagascar/gfx/test_d3d9_render.cpp \
  -I "$INC_DIRECTX" -I "$INC_WINDOWS" -I "$INC_NATIVE" \
  $(pkg-config --cflags sdl2) \
  -L "$LIB_DIR" -ldxvk_d3d9 \
  $(pkg-config --libs sdl2) \
  -o "$OUT"
echo "[render] binário: $OUT"
