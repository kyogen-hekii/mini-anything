#!/bin/zsh
# 使い方: build.command   (MK_STUB=1 で、足りない Hub / Link を代役にした確認用ビルドを build/stub に作る)
# 作るだけで起動はしない。
set -euo pipefail
S="${0:A:h}"; L="${S:h}"; N="MiniKVM Portrait.app"; A="$S/$N"
src=("$S/main.m" "$L/Engine/VPDisplay.m" "$L/Compose/Text.m"); def=()
[[ "${MK_STUB:-0}" == 1 ]] && { A="$S/build/stub/$N"; src+=("$S/Stub.m"); }
for m in Hub Link; do
  if [[ -f "$L/$m/$m.m" && -f "$L/$m/$m.h" ]]; then src+=("$L/$m/$m.m")
  elif [[ "${MK_STUB:-0}" == 1 ]]; then def+=("-DMK_STUB_${(U)m}=1")
  else print -u2 "エラー: $m/$m.h と $m/$m.m がそろっていません。"; exit 1; fi
done
mkdir -p "$S/build" "$A/Contents/MacOS"
T="$S/build/MiniKVMPortrait.$$"
trap 'rm -f "$T"' EXIT
clang -arch arm64 -mmacosx-version-min=14.4 -fobjc-arc -fblocks -O2 -Wall -Wextra -Wno-unused-parameter $def $src -o "$T" \
  -framework Cocoa -framework ScreenCaptureKit -framework CoreGraphics -framework ApplicationServices -framework Carbon \
  -framework CoreMedia -framework CoreVideo -framework QuartzCore -framework CoreImage -framework IOSurface -framework CoreAudio
mv -f "$T" "$A/Contents/MacOS/MiniKVMPortrait"
cp "$S/Info.plist" "$A/Contents/Info.plist"
plutil -lint -s "$A/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$A"
codesign --verify --strict "$A"
print "作成: $A"
