#!/usr/bin/env bash
# Redraws the README images in docs/ from the real panel with made-up clips.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p docs
STASH_SCREENSHOTS="$PWD/docs" ./scripts/test.sh --filter ScreenshotTests "$@"
sips -s format png -z 256 256 Resources/Stash.icns --out docs/icon.png >/dev/null
echo "Wrote docs/"
