#!/bin/sh
# Renders the website's app screenshots offscreen and saves them as WebP:
#   scripts/render-website-assets.sh [output folder]   (default build/website-assets)
#
# Runs WebsiteAssetRenderTests, which draws the wheels, tool editors and
# Settings panes at 2× in dark mode, with sample files it makes itself.
# Nothing appears on screen and OpenShelf isn't launched. The PNGs are kept
# in <output>/png; the WebPs go in <output>. Needs cwebp, or ffmpeg with
# libwebp; Tags is skipped without ffmpeg and ffprobe.
set -eu

cd "$(dirname "$0")/.."
out="${1:-build/website-assets}"
mkdir -p "$out/png"
out="$(cd "$out" && pwd)"
rm -f "$out"/png/*.png

# SwiftPM's test runner needs Xcode's toolchain, not the Command Line Tools'.
if [ -z "${DEVELOPER_DIR:-}" ] && [ -d /Applications/Xcode.app/Contents/Developer ]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

OPENSHELF_RENDER_ASSETS="$out/png" swift test --filter WebsiteAssetRenderTests

cwebp="$(command -v cwebp || true)"
[ -n "$cwebp" ] || [ ! -x /opt/homebrew/bin/cwebp ] || cwebp=/opt/homebrew/bin/cwebp
ffmpeg="$(command -v ffmpeg || true)"
[ -n "$ffmpeg" ] || [ ! -x /opt/homebrew/bin/ffmpeg ] || ffmpeg=/opt/homebrew/bin/ffmpeg

for png in "$out"/png/*.png; do
    webp="$out/$(basename "$png" .png).webp"
    if [ -n "$cwebp" ]; then
        "$cwebp" -quiet -q 90 -alpha_q 100 "$png" -o "$webp"
    elif [ -n "$ffmpeg" ]; then
        "$ffmpeg" -v error -y -i "$png" -c:v libwebp -quality 90 "$webp"
    else
        echo "No cwebp or ffmpeg: the PNGs are in $out/png" >&2
        exit 1
    fi
    echo "$webp"
done
