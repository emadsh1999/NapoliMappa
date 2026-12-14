#!/usr/bin/env bash
set -euo pipefail

# Downloads and extracts the GTFS feeds used by HowToGo.
# Files land in GTFS/<operator>/ and are git-ignored.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FEED_DIR="$ROOT/GTFS"
mkdir -p "$FEED_DIR/anm" "$FEED_DIR/eav" "$FEED_DIR/trenitalia"

echo "→ ANM (bus, metro L1/L6, funicolari)"
curl -L --fail --silent --show-error \
  "https://www.anm.it/google/google-transit.zip" \
  -o "$FEED_DIR/anm.zip"
unzip -oq "$FEED_DIR/anm.zip" -d "$FEED_DIR/anm"
rm -f "$FEED_DIR/anm.zip"

echo "→ EAV (Circumvesuviana, Cumana, Circumflegrea, bus)"
curl -L --fail --silent --show-error \
  "https://www.wimob.it/cfile/download.php?file=google-transit.zip" \
  -o "$FEED_DIR/eav.zip"
unzip -oq "$FEED_DIR/eav.zip" -d "$FEED_DIR/eav"
rm -f "$FEED_DIR/eav.zip"

echo "→ Trenitalia (Metro Line 2 corridor; CC BY 4.0)"
curl -L --fail --silent --show-error \
  "https://raw.githubusercontent.com/deryclem/trenitalia-gtfs/main/gtfs-trenitalia.zip" \
  -o "$FEED_DIR/trenitalia.zip"
unzip -oq "$FEED_DIR/trenitalia.zip" -d "$FEED_DIR/trenitalia"
rm -f "$FEED_DIR/trenitalia.zip"

echo "Done. Feeds in: $FEED_DIR"
ls -1 "$FEED_DIR/anm" | head -5
echo "…"
ls -1 "$FEED_DIR/eav" | head -5
echo "…"
ls -1 "$FEED_DIR/trenitalia" | head -5
