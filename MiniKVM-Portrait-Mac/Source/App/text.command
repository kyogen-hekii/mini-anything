#!/bin/zsh
# 文字の受け渡しと選択肢の同一性の自動テスト。Hub / Link / 仮想画面 / 画面一覧は代役で、窓の表示も許可の要求もしない。
set -euo pipefail
S="${0:A:h}"; mkdir -p "$S/build"
clang -arch arm64 -mmacosx-version-min=14.4 -fobjc-arc -fblocks -O2 -g -Wall -Wextra -Wno-unused-parameter -Wno-unused-function \
  "$S/text.m" "$S/../Compose/Text.m" -o "$S/build/text" -framework Cocoa -framework CoreGraphics -framework ApplicationServices -framework QuartzCore -framework CoreAudio
rc=0; out="$("$S/build/text" 2>&1)" || rc=$?
print -r -- "$out"
[[ "$out" != *秘密* ]] || { print -u2 "NG  本文が出力に漏れました。"; exit 1; }
exit $rc
