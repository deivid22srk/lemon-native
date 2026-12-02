#!/usr/bin/env bash
# scripts/build-render-d3d8.sh — constrói o teste D3D8 (API do Madagascar) contra o
# DXVK 2.x nativo (dxvk-native), que traz o backend D3D8. Ver third_party/README.md.
#
# Uso: DXVK2_SRC=<dir> DXVK2_BUILD=<dir> scripts/build-render-d3d8.sh
set -euo pipefail
DXVK2_SRC="${DXVK2_SRC:-/tmp/dxvk2}"
DXVK2_BUILD="${DXVK2_BUILD:-/tmp/dxvk2/build-host}"
OUT="${OUT:-/tmp/lemon-d3d8-test}"

g++ -O2 -std=c++17 \
  ports/madagascar/gfx/test_d3d8_render.cpp \
  -I "$DXVK2_SRC/include/native/directx" -I "$DXVK2_SRC/include/native/windows" -I "$DXVK2_SRC/include/native" \
  $(pkg-config --cflags sdl2) \
  -L "$DXVK2_BUILD/src/d3d8" -ldxvk_d3d8 \
  $(pkg-config --libs sdl2) \
  -o "$OUT"
echo "[render-d3d8] binário: $OUT"
