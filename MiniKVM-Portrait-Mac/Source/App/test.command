#!/bin/zsh
# 窓の表示・画面収録・仮想画面・許可の要求を一切行わない自動テスト (Hub / Link / 仮想画面 / 画面一覧はすべて代役)
set -euo pipefail
S="${0:A:h}"; mkdir -p "$S/build"
clang -arch arm64 -mmacosx-version-min=14.4 -fobjc-arc -fblocks -O2 -g -Wall -Wextra -Wno-unused-parameter -Wno-unused-function \
  "$S/tests.m" -o "$S/build/tests" -framework Cocoa -framework CoreGraphics -framework ApplicationServices -framework QuartzCore
"$S/build/tests" "$S/build"
