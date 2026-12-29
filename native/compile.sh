#!/bin/bash
# Compile the same native code for the app and the isolated WebKit checks.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
src="$1"
bin="$2"
shift 2
sdk="$(xcrun --show-sdk-path)"
temp="$(mktemp -d "${TMPDIR:-/tmp}/nmw-compile.XXXXXXXX")"
trap 'rm -rf "$temp"' EXIT
# Some upgraded command-line tools ship the same SwiftBridging module twice.
# Mask the duplicate only in this compiler process, never edit the installed toolchain.
maps="$(dirname "$(xcrun -f swiftc)")/../include/swift"
overlay=()
if [[ -f "$maps/bridging.modulemap" && -f "$maps/module.modulemap" ]] &&
   grep -q 'module SwiftBridging ' "$maps/module.modulemap" &&
   grep -q 'module SwiftBridging ' "$maps/bridging.modulemap"; then
  maps="$(cd "$maps" && pwd -P)"
  : > "$temp/empty.h"
  printf '{"version":0,"roots":[{"type":"file","name":"%s/module.modulemap","external-contents":"%s/empty.h"}]}' "$maps" "$temp" >"$temp/overlay.json"
  overlay=(-vfsoverlay "$temp/overlay.json" -Xcc -ivfsoverlay -Xcc "$temp/overlay.json")
fi
parts=()
for arch in "$@"; do
  args=(-target "$arch-apple-macosx12.0" -sdk "$sdk")
  xcrun swiftc "${args[@]}" -swift-version 5 -parse-as-library -module-name WidgetGlass -whole-module-optimization -O \
    -Xfrontend -disable-autolink-framework -Xfrontend ScreenCaptureKit ${overlay[@]+"${overlay[@]}"} \
    -emit-objc-header-path "$temp/WidgetGlass-Swift.h" -emit-object "$here"/{Backdrop,AdaptiveGlass}.swift -o "$temp/glass.o"
  xcrun clang -arch "$arch" -isysroot "$sdk" -mmacosx-version-min=12.0 -fobjc-arc -O2 -Wall \
    -I"$temp" -I"$(dirname "$bin")" -I"$(dirname "$src")" -c "$src" -o "$temp/host.o"
  xcrun swiftc "${args[@]}" "$temp/host.o" "$temp/glass.o" -framework Cocoa -framework WebKit \
    -Xlinker -weak_framework -Xlinker ScreenCaptureKit -o "$temp/$arch"
  parts+=("$temp/$arch")
done
xcrun lipo -create "${parts[@]}" -output "$bin"
