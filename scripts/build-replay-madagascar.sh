#!/usr/bin/env bash
# scripts/build-replay-madagascar.sh — constrói o replay FIEL do pipeline D3D8 do
# Madagascar (gfx/replay_madagascar.cpp) contra o DXVK 2.6 nativo (host x86_64).
#
# Uso: DXVK2_SRC=<dir> DXVK2_BUILD=<dir> scripts/build-replay-madagascar.sh
set -euo pipefail
DXVK2_SRC="${DXVK2_SRC:-/opt/dxvk2}"
DXVK2_BUILD="${DXVK2_BUILD:-/tmp/dxvk2-host}"
OUT="${OUT:-/tmp/lemon-madagascar-replay}"

g++ -O2 -std=c++17 \
  ports/madagascar/gfx/replay_madagascar.cpp \
  -I "$DXVK2_SRC/include/native/directx" -I "$DXVK2_SRC/include/native/windows" -I "$DXVK2_SRC/include/native" \
  $(pkg-config --cflags sdl2) \
  -L "$DXVK2_BUILD/src/d3d8" -ldxvk_d3d8 \
  $(pkg-config --libs sdl2) \
  -o "$OUT"
echo "[replay-madagascar] binário: $OUT"
