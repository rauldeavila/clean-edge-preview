#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT_FILE="$ROOT_DIR/dist/clean-edge-preview.aseprite-extension"
mkdir -p "$ROOT_DIR/dist"
cd "$ROOT_DIR"
rm -f "$OUT_FILE"
zip -q "$OUT_FILE" package.json main.lua clean_edge.lua clean-edge-preview.aseprite-keys README.md LICENSE
echo "$OUT_FILE"
