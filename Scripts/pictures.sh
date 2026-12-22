#!/bin/zsh
# Draws the pictures of the README again, into docs/images. Run it when Wingsuit's interface has changed, look at the
# pictures, and commit them.
#
#   ./Scripts/pictures.sh             all of them (a few minutes, most of it for the demo)
#   ./Scripts/pictures.sh hero,demo   only these
#
# Wingsuit draws them itself, from its own interface on a made-up screen, without anything showing on yours: see
# Sources/App/Pictures.swift. It needs a debug build, which this makes first, and a Mac with a Retina display. Where nothing
# has changed, the files stay the same, so git shows which pictures are new.
set -euo pipefail
cd "$(dirname "$0")/.."

# Named with commas or spaces between them.
only=()
[[ $# -gt 0 ]] && only=(--only "${(j:,:)@}")

# Signed for this Mac only: it runs once, from here, and must not wait for an answer about the keychain.
WINGSUIT_AD_HOC=1 ./Scripts/build.sh --debug

echo "Drawing the pictures…"
build/Wingsuit.app/Contents/MacOS/Wingsuit --pictures docs/images "${only[@]}"

echo "Done. Look at them in docs/images, and at the page with ./Scripts/test.sh, which checks its links and pictures."
