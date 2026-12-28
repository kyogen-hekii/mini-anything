#!/bin/zsh
# 画面表示・画面収録・仮想画面を使わない自動テスト
set -euo pipefail
S="${0:A:h}"; mkdir -p "$S/build"
clang -arch arm64 -mmacosx-version-min=14.0 -fobjc-arc -fblocks -O2 -g -Wall -Wextra -Wno-unused-parameter \
  "$S/tests.m" -o "$S/build/tests" -framework Cocoa -framework CoreGraphics -framework QuartzCore -framework CoreText -framework CoreVideo
"$S/build/tests" "$S/build"
