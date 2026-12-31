#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ "$(uname -s)" != Darwin ]]; then
    echo "请在安装了 Xcode 命令行工具的 Mac 上运行。"
    exit 1
fi
app="build/分音.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/Info.plist "$app/Contents/"
cp Resources/FenYin.icns "$app/Contents/Resources/"
xcrun --sdk macosx clang -std=c11 -O2 -Wall Tests/GainTests.c -o build/GainTests
./build/GainTests
xcrun --sdk macosx clang -arch x86_64 -arch arm64 -mmacosx-version-min=14.2 \
  -fobjc-arc -fblocks -O2 -Wall -Wextra -Wno-unused-parameter \
  Sources/main.m Sources/Audio.m -framework Cocoa -framework CoreAudio \
  -o "$app/Contents/MacOS/FenYin"
codesign --force --sign - "$app"
codesign --verify --strict --verbose=2 "$app"
ditto -c -k --keepParent "$app" build/FenYin-macOS.zip
echo "构建完成。双击 build 下的分音.app 即可启动。"
