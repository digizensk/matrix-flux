#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
bundle="$stage/Matrix Flux.saver"
mkdir -p build
mkdir -p "$bundle/Contents/"{MacOS,Resources}
flags=(-O3 -fobjc-arc -Wall -Wextra -arch arm64 -mmacosx-version-min=14.0
       -framework Cocoa -framework Metal -framework QuartzCore -framework ScreenSaver -framework CoreText -framework IOKit)
plutil -lint Sources/Info.plist
cp -X Sources/Info.plist "$bundle/Contents/"
cp -X Sources/Rain.metal "$bundle/Contents/Resources/"
cp -X assets/thumbnail*.png "$bundle/Contents/Resources/"
xcrun clang "${flags[@]}" -bundle Sources/FluxView.m Sources/FluxRenderer.m -o "$bundle/Contents/MacOS/MatrixFlux"
codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"
ditto --norsrc "$bundle" "build/Matrix Flux.saver"
codesign --verify "build/Matrix Flux.saver"
if [[ "${1:-}" == test ]]; then
    xcrun clang "${flags[@]}" -I Sources Tests/Check.m -o build/check
    build/check "$PWD/build/Matrix Flux.saver"
fi
