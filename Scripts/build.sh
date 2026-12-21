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

# With the identity made by Scripts/make-signing-identity.sh, every build is signed the
# same way, and macOS keeps Wingsuit's permissions when it is updated. Without it, the
# build is signed for this Mac only ("ad hoc"): macOS ties the screen and accessibility
# permissions to that exact build, so rebuilding means granting them again.
# awk reads the whole list: stopping at the first match could leave security writing into
# a closed pipe, which pipefail would turn into a failed build.
identity="$(security find-identity -p codesigning 2>/dev/null \
  | awk '/"Wingsuit Local Signing"/ && !found { print $2; found = 1 }' || true)"
# WINGSUIT_AD_HOC=1 signs this build for this Mac only, even when the identity exists
# (for test builds that must never wait on a keychain question).
[[ "${WINGSUIT_AD_HOC:-}" == 1 ]] && identity=""
signed=""
if [[ -n "$identity" ]]; then
  echo "Signing with “Wingsuit Local Signing”…"
  # No timestamp: Apple's timestamp server may refuse a self-signed identity, and then
  # signing would fail.
  if codesign --force --sign "$identity" --timestamp=none --identifier local.wingsuit.app "$app"; then
    signed="yes"
  else
    echo "Couldn’t sign with “Wingsuit Local Signing”, so this build is signed for this Mac only," >&2
    echo "and macOS will ask for Wingsuit’s permissions again." >&2
  fi
else
  echo "Signing…"
fi
[[ -n "$signed" ]] || codesign --force --sign - --identifier local.wingsuit.app "$app"
codesign --verify --strict "$app"

echo "Built $app"
