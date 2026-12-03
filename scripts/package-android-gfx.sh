#!/usr/bin/env bash
# scripts/package-android-gfx.sh — copia as libs gráficas nativas (DXVK 2.6 +
# SDL2) compiladas para aarch64-android para o jniLibs do app, com nomes SEM
# versão (APK não carrega symlinks). Fonte padrão: /opt/lemon-dxvk-android/arm64-v8a
# (produzido por scripts/build-dxvk-android.sh). Ver docs/DXVK-ANDROID.md.
set -euo pipefail
SRC="${GFX_SRC:-/opt/lemon-dxvk-android/arm64-v8a}"
DST="${GFX_DST:-app/app/src/main/jniLibs/arm64-v8a}"
mkdir -p "$DST"
for lib in libdxvk_d3d8.so libdxvk_d3d9.so libdxvk_dxgi.so libdxvk_d3d11.so libSDL2.so; do
  if [ -f "$SRC/$lib" ]; then cp "$SRC/$lib" "$DST/"; echo "  $lib"
  else echo "  (ausente) $lib" >&2; fi
done
echo "=== hashes ==="
(cd "$DST" && sha256sum *.so)
