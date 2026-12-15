#!/bin/zsh
# Akapen Pad 1.0 ビルドスクリプト
# 入力: ./main.swift ./Info.plist ../examples/Demo.html
# 出力: ./Akapen Pad.app（macOS 13+ / arm64+x86_64 ユニバーサル / アドホック署名）
# この Mac フォルダ内だけを変更します。/Applications 等の既存アプリ、既定アプリ設定には触れません。
# --pad-test はビルドでは実行しません。ネットワーク通信は行いません。
emulate -R zsh
set -euo pipefail
umask 022

die() { print -u2 -- "エラー: $*"; exit 1; }
pb() { /usr/libexec/PlistBuddy -c "Print :$1" "$2" 2>/dev/null; }

(( EUID != 0 )) || die "管理者(root/sudo)では実行しないでください。"

here=${0:A:h}
cd -- "$here"
swift_src=$here/main.swift
plist=$here/Info.plist
html=$here/../examples/Demo.html
app=$here/"Akapen Pad.app"
bundle_id=local.akapen.pad

ver=$(sw_vers -productVersion)
(( ${ver%%.*} >= 13 )) || die "macOS 13 以降が必要です（現在: $ver）。"
xcode-select -p >/dev/null 2>&1 || die "Xcode Command Line Tools が必要です。ターミナルで xcode-select --install を実行してください。"

for f in $swift_src $plist $html; do
  [[ -f $f ]] || die "入力ファイルがありません: $f"
done
plutil -lint -s "$plist" || die "Info.plist が不正です。"
[[ $(pb CFBundleIdentifier "$plist") == "$bundle_id" ]] || die "Info.plist の CFBundleIdentifier が $bundle_id ではありません。"
exe=$(pb CFBundleExecutable "$plist") || die "Info.plist に CFBundleExecutable がありません。"
[[ $exe =~ '^[A-Za-z0-9._-]+$' ]] || die "CFBundleExecutable が不正です: $exe"

work=$(mktemp -d "$here/.build.XXXXXX")
trap 'rm -rf -- "$work"' EXIT
trap 'exit 130' INT TERM

sdk=$(xcrun --sdk macosx --show-sdk-path)
stage=$work/"Akapen Pad.app"
mkdir -p -- "$stage/Contents/MacOS" "$stage/Contents/Resources"

for arch in arm64 x86_64; do
  print -- "コンパイル中 ($arch)…"
  xcrun --sdk macosx swiftc -swift-version 5 -O -module-name AkapenPad \
    -target "$arch-apple-macos13.0" -sdk "$sdk" \
    -framework AppKit -framework WebKit \
    "$swift_src" -o "$work/bin-$arch"
done

bin=$stage/Contents/MacOS/$exe
lipo -create -output "$bin" "$work/bin-arm64" "$work/bin-x86_64"
lipo "$bin" -verify_arch arm64 x86_64
cp -X "$plist" "$stage/Contents/Info.plist"
cp -X "$html" "$stage/Contents/Resources/Demo.html"

print -- "アドホック署名中…"
codesign --force --sign - --timestamp=none "$stage"
codesign --verify --strict "$stage"

[[ ! -L $app ]] || die "$app がシンボリックリンクのため中止します。"
if [[ -e $app ]]; then
  [[ $(pb CFBundleIdentifier "$app/Contents/Info.plist") == "$bundle_id" ]] || die "既存の $app は本ビルドの成果物ではないため変更しません。"
  rm -rf -- "$app"
fi
mv -- "$stage" "$app"

print -- "完了: $app"
print -- "動作確認（任意・手動）: \"$app/Contents/MacOS/$exe\" --pad-test"
