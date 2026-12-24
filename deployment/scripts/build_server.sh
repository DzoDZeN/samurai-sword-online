#!/usr/bin/env bash
# Builds the Linux dedicated server export into export/server/.
# Run on a Linux/macOS machine with Godot 4.8 and the Linux export templates:
#
#   GODOT_BIN=/path/to/godot ./deployment/scripts/build_server.sh
#
# On Windows use deployment/scripts/build_server.ps1 instead.
# Artifacts: export/server/SamuraiSwordServer.x86_64 and SamuraiSwordServer.pck
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
GODOT_BIN="${GODOT_BIN:-godot}"
PRESET="Linux Dedicated Server"
OUT_DIR="$ROOT/export/server"
OUT_BIN="$OUT_DIR/SamuraiSwordServer.x86_64"
OUT_PCK="$OUT_DIR/SamuraiSwordServer.pck"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1 && [[ ! -x "$GODOT_BIN" ]]; then
  echo "[build] Godot binary not found: $GODOT_BIN (set GODOT_BIN)" >&2
  exit 2
fi

mkdir -p "$OUT_DIR"

# Make sure the import cache exists; --import may return a non-zero code even
# when it succeeds, so its status is intentionally ignored.
"$GODOT_BIN" --headless --path "$ROOT" --import >/dev/null 2>&1 || true

"$GODOT_BIN" --headless --path "$ROOT" --export-release "$PRESET" "$OUT_BIN"

if [[ ! -s "$OUT_BIN" || ! -s "$OUT_PCK" ]]; then
  echo "[build] Export failed: artifacts are missing in $OUT_DIR" >&2
  exit 1
fi
chmod +x "$OUT_BIN"
echo "[build] Server export ready:"
ls -lh "$OUT_BIN" "$OUT_PCK"
