#!/usr/bin/env bash
# Build Stash.app. Pass --install to copy it to ~/Applications and (re)launch it.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --arch arm64

APP="build/Stash.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --arch arm64 --show-bin-path)/Stash" "$APP/Contents/MacOS/Stash"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/Stash.icns "$APP/Contents/Resources/Stash.icns"

# Sign with a stable identity so the Accessibility permission survives rebuilds.
# Override with STASH_SIGN_IDENTITY="..." ; falls back to ad-hoc ("-").
IDENTITY="${STASH_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development|Developer ID Application/ {print $2; exit}')}"
codesign --force --options runtime --sign "${IDENTITY:--}" "$APP"
echo "Built $APP (signed with: ${IDENTITY:-ad-hoc})"

if [[ "${1:-}" == "--install" ]]; then
  DEST="$HOME/Applications/Stash.app"
  mkdir -p "$HOME/Applications"
  pkill -x Stash 2>/dev/null && sleep 0.5 || true
  rm -rf "$DEST"
  cp -R "$APP" "$DEST"
  open "$DEST"
  echo "Installed and launched $DEST"
fi
