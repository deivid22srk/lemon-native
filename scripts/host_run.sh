#!/usr/bin/env bash
# scripts/host_run.sh — carrega a lib do port e chama a ABI (validate + build)
# na pasta REAL do jogo. Prova o fluxo launcher→port sem Android.
#   scripts/host_run.sh <lib.so> <game_dir>
set -euo pipefail
LIB="${1:?uso: host_run.sh <lib.so> <game_dir>}"
GAME="${2:?uso: host_run.sh <lib.so> <game_dir>}"
DIR="$(dirname "$0")"

cc -O2 -o /tmp/lemon_host "$DIR/host_run.c" -ldl
/tmp/lemon_host "$LIB" "$GAME"
