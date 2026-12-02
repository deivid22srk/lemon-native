#!/usr/bin/env bash
# scripts/dev-termux.sh — setup do Termux no aparelho (dev/teste no X11).
set -euo pipefail
echo "[termux] instalando dependências (confirme com pkg search no seu aparelho):"
pkg update -y
# Nomes verificados na doc do Termux. Ajuste com `pkg search <nome>` se mudar.
pkg install -y \
  clang make cmake ninja pkg-config git \
  sdl2 vulkan-loader vulkan-tools mesa-vulkan-icd-freedreno || true
# Termux:X11 (app + pacote)
pkg install -y termux-x11-nightly x11-repo || true
pkg install -y xorg-server-xvfb xdotool imagemagick || true
echo "[termux] pronto. Rode: termux-x11 :0 & ; export DISPLAY=:0"
echo "[termux] Turnip: VK_ICD_FILENAMES=\$PREFIX/share/vulkan/icd.d/freedreno_icd.aarch64.json"
