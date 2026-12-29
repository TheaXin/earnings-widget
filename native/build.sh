#!/bin/bash
# 构建「牛马鼓励器.app」—— 不依赖 Xcode，只需 Command Line Tools（clang 和 swiftc）
# 产物是 arm64 + x86_64 通用二进制，ad-hoc 签名，可直接在本机双击运行。
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
APP="${1:-$ROOT/dist/牛马鼓励器.app}"
BIN="$APP/Contents/MacOS/NiuMaWidget"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "▸ 编译原生壳（arm64 + x86_64）"
bash native/compile.sh native/main.m "$BIN" arm64 x86_64

echo "▸ 打包资源"
cp native/Info.plist "$APP/Contents/Info.plist"
mkdir -p "$APP/Contents/Resources/app"
cp app/{dashboard,widget}.html "$APP/Contents/Resources/app/"
cp native/NiuMaPurpleCow.icns "$APP/Contents/Resources/"

echo "▸ ad-hoc 签名"
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"

SIZE=$(du -sh "$APP" | cut -f1)
ARCHS=$(lipo -archs "$BIN" 2>/dev/null || echo "?")
echo "▸ 完成 → $APP  ($SIZE, $ARCHS)"
echo "  open \"$APP\""
