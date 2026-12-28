#!/bin/zsh
# 使い方: build.command   (VP_STUB=1 で Engine なしの模擬専用ビルドを build/stub に作る)
set -euo pipefail
S="${0:A:h}"; N="MiniKVM Portrait Lab.app"
if [[ "${VP_STUB:-0}" == 1 ]]; then E="$S/EngineStub.m"; A="$S/build/stub/$N"
else
  E="$S/../Engine/VPDisplay.m"; A="$S/$N"
  [[ -f "$E" ]] || { print -u2 "エラー: Engine/VPDisplay.m がありません。"; exit 1; }
fi
mkdir -p "$S/build" "$A/Contents/MacOS"
T="$S/build/PortraitLab.$$"
trap 'rm -f "$T"' EXIT
clang -arch arm64 -mmacosx-version-min=14.0 -fobjc-arc -fblocks -O2 -Wall -Wextra -Wno-unused-parameter \
  "$S/main.m" "$E" -o "$T" -framework Cocoa -framework ScreenCaptureKit -framework CoreGraphics -framework CoreMedia \
  -framework CoreVideo -framework QuartzCore -framework CoreImage -framework CoreText -framework IOSurface
mv -f "$T" "$A/Contents/MacOS/PortraitLab"
cp "$S/Info.plist" "$A/Contents/Info.plist"
plutil -lint -s "$A/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$A"
codesign --verify --strict "$A"
print "作成: $A"
