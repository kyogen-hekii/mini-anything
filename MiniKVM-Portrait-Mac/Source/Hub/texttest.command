#!/bin/zsh
# 文字入力・padKey・Haas受け渡しの自動テスト。実アプリ・実入力欄・キー送信・プロセス起動は使わない
set -euo pipefail
S="${0:A:h}"; mkdir -p "$S/build"
if grep -nE 'NSLog|os_log|printf|NSPasteboard|CGEventPost\(|CGEventTap' "$S/Hub.m"; then echo "FAIL 禁止された呼び出し"; exit 1; fi
# Haasへは起動中アプリの実行ファイルにNSTaskで引数1個だけ。シェル・シグナル・アプリ起動・設定の読み書きは禁止
if grep -nE 'system\(|popen|posix_spawn|exec[lv][a-z]*\(|/bin/|kill\(|terminate\]|interrupt\]|openApplication|openURL|launchApplication|NSUserDefaults|CFPreferences' "$S/Hub.m"; then
  echo "FAIL 禁止された起動方法"; exit 1; fi
if [[ "$(grep -c 'NSTask new' "$S/Hub.m")" != 1 ]]; then echo "FAIL 起動箇所は1か所だけ"; exit 1; fi
clang -arch arm64 -mmacosx-version-min=14.4 -fobjc-arc -fblocks -O1 -g -Wall -Wextra -Wno-unused-parameter \
  "$S/texttest.m" -o "$S/build/texttest" -framework Cocoa -framework ScreenCaptureKit -framework CoreGraphics \
  -framework ApplicationServices -framework Carbon -framework CoreMedia -framework CoreVideo
"$S/build/texttest"
