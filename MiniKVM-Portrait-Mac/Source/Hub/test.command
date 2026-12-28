#!/bin/zsh
# 実ウィンドウ・画面収録・入力送信を使わない自動テスト
set -euo pipefail
S="${0:A:h}"; mkdir -p "$S/build"
clang -arch arm64 -mmacosx-version-min=14.4 -fobjc-arc -fblocks -O1 -g -Wall -Wextra -Wno-unused-parameter \
  "$S/tests.m" -o "$S/build/tests" -framework Cocoa -framework ScreenCaptureKit -framework CoreGraphics \
  -framework ApplicationServices -framework Carbon -framework CoreMedia -framework CoreVideo
"$S/build/tests"
