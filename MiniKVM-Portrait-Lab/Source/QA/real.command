#!/bin/bash
# Manual run: creates and removes one virtual display. --build-only compiles without running.
set -eu
cd "$(dirname "$0")"
mkdir -p build
clang -fobjc-arc -fblocks -Wall -Wextra -mmacosx-version-min=14.0 -o build/Real Real.m ../Engine/VPDisplay.m \
  -framework AppKit -framework ScreenCaptureKit -framework CoreGraphics -framework CoreMedia \
  -framework CoreVideo -framework QuartzCore -framework CoreImage
[ "${1:-}" = "--build-only" ] && exit 0
code=0
./build/Real "$PWD/real-result.txt" || code=$?
echo "exit $code (0 PASS, 2 PARTIAL, 1 FAIL, 3 TIMEOUT)"
exit "$code"
