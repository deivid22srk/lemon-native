#!/usr/bin/env bash
# scripts/screenshot.sh — captura a tela (X11) para ports/<id>/docs/screenshots/
# Uso: scripts/screenshot.sh <port-id> <descrição>
set -euo pipefail
PORT="${1:?uso: screenshot.sh <port-id> <descrição>}"
DESC="${2:?uso: screenshot.sh <port-id> <descrição>}"
DISP="${LEMON_DISPLAY:-:99}"
OUT="ports/$PORT/docs/screenshots/$(date +%Y%m%d-%H%M)-$DESC.png"
mkdir -p "ports/$PORT/docs/screenshots"
if command -v import >/dev/null 2>&1; then
  import -display "$DISP" -window root "$OUT"
elif command -v scrot >/dev/null 2>&1; then
  DISPLAY="$DISP" scrot "$OUT"
else
  echo "instale imagemagick (import) ou scrot" >&2; exit 1
fi
echo "$OUT"
