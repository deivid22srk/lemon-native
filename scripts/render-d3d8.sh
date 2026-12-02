#!/usr/bin/env bash
# scripts/render-d3d8.sh — prova de RENDER pela API EXATA do Madagascar
# (d3d8!Direct3DCreate8) sobre DXVK 2.x nativo -> Vulkan -> janela SDL2.
# Roda no dev-horst (Mesa lavapipe) e, com o mesmo binário, no Termux:X11 (Turnip).
#
# Uso: scripts/render-d3d8.sh <binário-d3d8> [segundos] [rótulo]
set -euo pipefail
BIN="${1:?uso: render-d3d8.sh <binário> [segundos] [rótulo]}"
SECS="${2:-6}"
LABEL="${3:-d3d8-render}"
DISP="${LEMON_DISPLAY:-:99}"
OUTDIR="/workspaces/lemon-native/ports/madagascar/docs/screenshots"
mkdir -p "$OUTDIR" "${XDG_RUNTIME_DIR:-/tmp/xdg}" 2>/dev/null || true
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/tmp/xdg}"
export DXVK_WSI_DRIVER="${DXVK_WSI_DRIVER:-SDL2}"

if ! xdpyinfo -display "$DISP" >/dev/null 2>&1; then
  Xvfb "$DISP" -screen 0 1024x600x24 >/tmp/xvfb.log 2>&1 &
  sleep 2
fi
export DISPLAY="$DISP"

echo "[render-d3d8] DISPLAY=$DISPLAY  driver=${VK_ICD_FILENAMES:-sistema}  WSI=$DXVK_WSI_DRIVER"
echo "[render-d3d8] executando $BIN por ${SECS}s"
"$BIN" >/tmp/render-d3d8.log 2>&1 &
PID=$!
sleep "$SECS"

STAMP=$(date +%Y%m%d-%H%M)
SHOT="$OUTDIR/${STAMP}-${LABEL}.png"
import -display "$DISP" -window root "$SHOT" 2>/dev/null || xwd -root -display "$DISP" | convert xwd:- "$SHOT" 2>/dev/null || true
kill "$PID" 2>/dev/null || true
wait "$PID" 2>/dev/null || true

echo "[render-d3d8] screenshot: $SHOT"
ls -l "$SHOT" 2>/dev/null || true
if [ -f "$SHOT" ]; then
  echo "--- histograma (prova de não-tela-preta) ---"
  convert "$SHOT" -format %c histogram:info:- 2>/dev/null | sort -rn | head -6
fi
echo "--- log do app (últimas 12 linhas) ---"
tail -12 /tmp/render-d3d8.log 2>/dev/null || true
