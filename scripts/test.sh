#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
developer="$(xcode-select -p)"
if [[ "$developer" == */CommandLineTools ]]; then
  # Standalone CLT ships Testing.framework without the Foundation overlay module.
  frameworks="$developer/Library/Developer/Frameworks"
  swift test --disable-xctest \
    -Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays \
    -Xswiftc -F -Xswiftc "$frameworks" \
    -Xlinker -F -Xlinker "$frameworks" -Xlinker -rpath -Xlinker "$frameworks" "$@"
else
  swift test "$@"
fi
