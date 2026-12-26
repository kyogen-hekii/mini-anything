#!/bin/zsh
set -eu
cd "${0:A:h}"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
app="$tmp/MiniKVM Desk.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
cp rex-init-example.lua "$app/Contents/Resources/"
for cpu in arm64 x86_64; do
 swiftc -swift-version 5 -target "$cpu-apple-macosx13.0" -O -framework Cocoa -framework ApplicationServices Core.swift Runner.swift Control.swift PadLayout.swift PadKeys.swift WorkspaceCore.swift Workspace.swift WebScrollCore.swift WebScroll.swift main.swift -o "$tmp/$cpu"
done
/usr/bin/lipo -create "$tmp/arm64" "$tmp/x86_64" -output "$app/Contents/MacOS/MiniKVMDesk"
/usr/bin/codesign --force -s - "$app"
/usr/bin/codesign --verify --strict "$app"
/usr/bin/ditto "$app" "$PWD/MiniKVM Desk.app"
/usr/bin/codesign --verify --strict "$PWD/MiniKVM Desk.app"
/usr/bin/lipo -archs "$PWD/MiniKVM Desk.app/Contents/MacOS/MiniKVMDesk"
