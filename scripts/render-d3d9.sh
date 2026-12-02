#!/usr/bin/env bash
# scripts/render-d3d9.sh — prova de RENDER: roda um app D3D9 nativo (DXVK) no X11
# e captura screenshots do frame. Funciona no dev-horst (Mesa lavapipe) e, com o
# mesmo binário, no Termux:X11 do aparelho (Turnip).
#
# Uso: scripts/render-d3d9.sh <binário-d3d9> [segundos]
set -euo pipefail
BIN="${1:?uso: render-d3d9.sh <binário> [segundos]}"
SECS="${2:-6}"
DISP="${LEMON_DISPLAY:-:99}"
OUTDIR="/workspaces/lemon-native/ports/madagascar/docs/screenshots"
mkdir -p "$OUTDIR" "$XDG_RUNTIME_DIR" 2>/dev/null || true
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/tmp/xdg}"

if ! xdpyinfo -display "$DISP" >/dev/null 2>&1; then
  Xvfb "$DISP" -screen 0 1024x600x24 >/tmp/xvfb.log 2>&1 &
  sleep 2
fi
export DISPLAY="$DISP"

echo "[render] DISPLAY=$DISPLAY  driver=${VK_ICD_FILENAMES:-sistema}"
echo "[render] executando $BIN por ${SECS}s"
"$BIN" >/tmp/render-d3d9.log 2>&1 &
PID=$!
sleep "$SECS"

STAMP=$(date +%Y%m%d-%H%M)
SHOT="$OUTDIR/${STAMP}-d3d9-render.png"
import -display "$DISP" -window root "$SHOT" 2>/dev/null || xwd -root -display "$DISP" | convert xwd:- "$SHOT" 2>/dev/null || true
kill "$PID" 2>/dev/null || true
wait "$PID" 2>/dev/null || true

echo "[render] screenshot: $SHOT"
ls -l "$SHOT" 2>/dev/null || true
echo "--- log do app (últimas 20 linhas) ---"
tail -20 /tmp/render-d3d9.log 2>/dev/null || true
