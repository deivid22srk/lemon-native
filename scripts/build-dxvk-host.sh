#!/usr/bin/env bash
# scripts/build-dxvk-host.sh — compila o DXVK 2.6 nativo p/ o HOST x86_64 (WSI SDL2).
# Necessário para o teste D3D8, o replay do Madagascar e a ponte real do interpretador.
#
# Uso: DXVK2_SRC=<dir> OUT=<dir> scripts/build-dxvk-host.sh
set -euo pipefail
DXVK2_SRC="${DXVK2_SRC:-/opt/dxvk2}"
BUILD="${BUILD:-/tmp/dxvk2-host}"

if [ ! -d "$DXVK2_SRC" ]; then
  echo "[dxvk-host] fonte ausente em $DXVK2_SRC" >&2
  exit 1
fi
if [ ! -f "$BUILD/src/d3d8/libdxvk_d3d8.so.0.20600" ]; then
  echo "[dxvk-host] meson setup $BUILD"
  meson setup "$BUILD" "$DXVK2_SRC" --buildtype release -Ddxvk_native_wsi=sdl2 >/tmp/dxvk-host-setup.log 2>&1
else
  echo "[dxvk-host] build já existe em $BUILD"
fi
echo "[dxvk-host] ninja -C $BUILD"
ninja -C "$BUILD" >/tmp/dxvk-host-build.log 2>&1
echo "[dxvk-host] OK:"
ls -1 "$BUILD"/src/d3d8/libdxvk_d3d8.so* "$BUILD"/src/d3d9/libdxvk_d3d9.so* 2>/dev/null
