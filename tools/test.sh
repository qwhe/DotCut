#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
built="build/Dot Cut.app"
codesign --verify --deep --strict "$built"
t=$(mktemp -d "$PWD/build/test.XXXXXXXX")
trap 'rm -rf "$t"' EXIT
bundle="$t/Smoke.app/Contents"
mkdir -p "$bundle/MacOS"
cp -R "$built/Contents/Helpers" "$bundle/"
cp Source/Info.plist "$bundle/"
plutil -replace CFBundleIdentifier -string local.dotcut.smoke "$bundle/Info.plist"
xcrun swiftc -target arm64-apple-macosx14.0 -swift-version 5 -module-cache-path "$PWD/build/modules" Source/{Engine,Music,Cover}.swift Tests/Smoke.swift -o "$bundle/MacOS/DotCut"
codesign -s - "$t/Smoke.app"
ff="$bundle/Helpers/ffmpeg"
PATH='' "$ff" -nostdin -v error -f rawvideo -pix_fmt yuv420p -video_size 640x360 -framerate 25 -i /dev/zero -f s16le -ar 48000 -ac 1 -i /dev/zero -t 8 -vf 'geq=lum=mod(X+N*4\,220)+16:cb=128:cr=128' -c:v libx264 -pix_fmt yuv420p -c:a aac "$t/fixture.mp4"
PATH='' "$bundle/MacOS/DotCut" "$t"
for f in fixture Demo; do
  PATH='' "$ff" -v error -xerror -i "$t/$f.mp4" -t 5 -map 0:v:0 -f hash -hash sha256 - > "$t/$f.hash"
done
cmp "$t/fixture.hash" "$t/Demo.hash"
echo "PASS decoded frames match"
