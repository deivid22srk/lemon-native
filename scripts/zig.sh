#!/usr/bin/env bash
# scripts/zig.sh — wrapper do Zig que mantém os caches em /tmp (que tem ~100 GB),
# evitando encher o volume /workspaces (loop de 32 GB). Use este wrapper/padrão
# em todos os builds para não estourar o disco do Codespace.
#
# Uso: scripts/zig.sh build test   (ou qualquer subcomando do zig)
set -euo pipefail
export ZIG_LOCAL_CACHE_DIR="${ZIG_LOCAL_CACHE_DIR:-/tmp/zig-local-cache}"
export ZIG_GLOBAL_CACHE_DIR="${ZIG_GLOBAL_CACHE_DIR:-/tmp/zig-global-cache}"
mkdir -p "$ZIG_LOCAL_CACHE_DIR" "$ZIG_GLOBAL_CACHE_DIR"
exec /opt/zig/zig "$@"
