#!/usr/bin/env bash
set -euo pipefail

SOURCE="s02/GM_Masasi_A16_35_1_S02_V5_LIVE_STANDALONE.html"
OUTPUT_DIR="vercel-public"

if [[ ! -s "$SOURCE" ]]; then
  echo "Standalone GM Masası HTML source is missing or empty: $SOURCE" >&2
  exit 1
fi

rm -rf "$OUTPUT_DIR"
mkdir -p "$OUTPUT_DIR"
cp "$SOURCE" "$OUTPUT_DIR/index.html"
