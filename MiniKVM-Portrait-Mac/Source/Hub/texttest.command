#!/bin/zsh
# 文字入力の自動テスト。実アプリ・実入力欄・キー送信は使わない
set -euo pipefail
S="${0:A:h}"; mkdir -p "$S/build"
if grep -nE 'NSLog|os_log|printf|NSPasteboard|CGEventPost\(|CGEventTap' "$S/Hub.m"; then echo "FAIL 禁止された呼び出し"; exit 1; fi
clang -arch arm64 -mmacosx-version-min=14.4 -fobjc-arc -fblocks -O1 -g -Wall -Wextra -Wno-unused-parameter \
  "$S/texttest.m" -o "$S/build/texttest" -framework Cocoa -framework ScreenCaptureKit -framework CoreGraphics \
  -framework ApplicationServices -framework Carbon -framework CoreMedia -framework CoreVideo
"$S/build/texttest"
