#!/usr/bin/env bash
# Run the tests. Works with full Xcode or just the Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")/.."

DEV="$(xcode-select -p)/Library/Developer"
FLAGS=()
if [[ -d "$DEV/Frameworks/Testing.framework" ]]; then
  # The Command Line Tools keep Swift Testing outside the default search paths.
  FLAGS=(-Xswiftc -F -Xswiftc "$DEV/Frameworks"
         -Xlinker -F -Xlinker "$DEV/Frameworks"
         -Xlinker -rpath -Xlinker "$DEV/Frameworks"
         -Xlinker -rpath -Xlinker "$DEV/usr/lib")
fi
swift test ${FLAGS[@]+"${FLAGS[@]}"} "$@"
