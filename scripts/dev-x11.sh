#!/usr/bin/env bash
# scripts/dev-x11.sh — ambiente de teste local (Termux:X11 no aparelho, ou Xvfb
# neste ambiente de dev). Sobe display, escolhe driver Vulkan e roda um binário.
#
# Uso:
#   scripts/dev-x11.sh <binário> [args...]
# Variáveis:
#   LEMON_DRIVER=turnip|x11-system   (no aparelho: turnip aponta VK_ICD_FILENAMES)
#   LEMON_DISPLAY=:99
set -euo pipefail

BIN="${1:?uso: dev-x11.sh <binário> [args...]}"; shift || true
DISP="${LEMON_DISPLAY:-:99}"
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/tmp/xdg}"; mkdir -p "$XDG_RUNTIME_DIR"

# Display: se Termux:X11 já está rodando, use-o; senão, sobe Xvfb (dev).
if ! xdpyinfo -display "$DISP" >/dev/null 2>&1; then
  if command -v Xvfb >/dev/null 2>&1; then
    echo "[dev-x11] subindo Xvfb $DISP"
    Xvfb "$DISP" -screen 0 1280x720x24 >/tmp/xvfb.log 2>&1 &
    sleep 2
  else
    echo "[dev-x11] nenhum display em $DISP e sem Xvfb. No Termux, inicie o app Termux:X11." >&2
    exit 1
  fi
fi
export DISPLAY="$DISP"

# Driver Vulkan
case "${LEMON_DRIVER:-auto}" in
  turnip)
    # No aparelho o Turnip é instalado pelo pacote mesa-vulkan-icd-freedreno.
    for f in /data/data/com.termux/files/usr/share/vulkan/icd.d/*freedreno* \
             /data/data/com.termux/files/usr/share/vulkan/icd.d/*turnip*; do
      [ -e "$f" ] && export VK_ICD_FILENAMES="$f"
    done
    echo "[dev-x11] driver: Turnip ($VK_ICD_FILENAMES:-não encontrado})"
    ;;
  x11-system)
    unset VK_ICD_FILENAMES || true
    echo "[dev-x11] driver: sistema"
    ;;
  auto)
    if [ -n "${VK_ICD_FILENAMES:-}" ]; then echo "[dev-x11] driver: $VK_ICD_FILENAMES"; fi
    ;;
esac

echo "[dev-x11] executando: $BIN $*"
timeout "${LEMON_TIMEOUT:-30}" "$BIN" "$@" 2>&1 | tee /tmp/lemon-dev-x11.log
