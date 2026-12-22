#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
[[ $(uname -s) == Darwin && $(uname -m) == arm64 ]] || { echo 'Build on an Apple Silicon Mac.' >&2; exit 1; }
mkdir -p build
(cd Sources && shasum -a 256 -c SHA256SUMS)
if [[ ! -x Sources/work/ffmpeg || ! -x Sources/work/ffprobe ]]; then bash Sources/rebuild.sh; fi
work=$(mktemp -d "$PWD/build/work.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
app="$work/Dot Cut.app"
resources="$app/Contents/Resources"
mkdir -p "$resources" "$app/Contents/MacOS"
flags=(-target arm64-apple-macosx14.0 -swift-version 5 -module-cache-path "$PWD/build/modules")
xcrun swiftc "${flags[@]}" Source/{Brand,Render}.swift -o "$work/render"
"$work/render" "$work"
cp "$work/DotCut.icns" "$resources/DotVictory.icns"
cp "$work/DotMark.png" LICENSE "$resources/"
cp Source/Info.plist "$app/Contents/"
xcrun swiftc "${flags[@]}" -O -module-name DotCut Source/{Brand,Engine,Music,Cover,Editor,Studio,Main}.swift -o "$app/Contents/MacOS/DotCut"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict "$app"
if [[ -e "build/Dot Cut.app" ]]; then mv "build/Dot Cut.app" "$work/old.app"; fi
mv "$app" build/
bash embed.sh
echo 'Built build/Dot Cut.app'
