#!/bin/zsh
# Builds Wingsuit.app into ./build using Apple's Command Line Tools (no Xcode needed).
#
#   ./Scripts/build.sh            optimised build
#   ./Scripts/build.sh --debug    quicker build, no optimisation
set -euo pipefail
cd "$(dirname "$0")/.."

mode="release"
[[ "${1:-}" == "--debug" ]] && mode="debug"

app="build/Wingsuit.app"
target="arm64-apple-macos14.0"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

# The icon is only drawn again when the drawing has changed. That runs beside the compiler.
icon="build/AppIcon.icns"
draw_icon() {
  [[ -f "$icon" && "$icon" -nt Scripts/icon/main.swift && "$icon" -nt Sources/Core/Logo.swift ]] && return
  swiftc -swift-version 5 -O -target "$target" -o build/make-icon Scripts/icon/main.swift Sources/Core/Logo.swift
  rm -rf build/AppIcon.iconset
  ./build/make-icon build/AppIcon.iconset >/dev/null
  iconutil -c icns -o "$icon" build/AppIcon.iconset
}
draw_icon &
icon_job=$!

echo "Compiling ($mode)…"
cores=$(sysctl -n hw.ncpu)
flags=(-swift-version 5 -target "$target" -module-name Wingsuit)
if [[ "$mode" == "release" ]]; then
  flags+=(-O -whole-module-optimization -num-threads "$cores")
else
  flags+=(-Onone -D DEBUG -j "$cores")
fi
swiftc "${flags[@]}" -o "$app/Contents/MacOS/Wingsuit" Sources/Core/*.swift Sources/App/*.swift

wait $icon_job
cp "$icon" "$app/Contents/Resources/AppIcon.icns"
cp Resources/Info.plist "$app/Contents/Info.plist"
printf 'APPL????' > "$app/Contents/PkgInfo"

echo "Signing…"
# Signed for this Mac only ("ad hoc"). macOS ties the screen and accessibility
# permissions to this exact build, so rebuilding means granting them again.
codesign --force --sign - --identifier local.wingsuit.app "$app"
codesign --verify --strict "$app"

echo "Built $app"
