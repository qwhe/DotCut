#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
command -v ffmpeg >/dev/null && command -v ffprobe >/dev/null || { echo 'Install FFmpeg first.' >&2; exit 1; }
mkdir -p build
t=$(mktemp -d "$PWD/build/test.XXXXXXXX")
trap 'rm -rf "$t"' EXIT
ffmpeg -v error -f lavfi -i 'testsrc2=size=640x360:rate=25' -f lavfi -i 'sine=frequency=440:sample_rate=48000' -t 8 -c:v libx264 -pix_fmt yuv420p -c:a aac "$t/fixture.mp4"
xcrun swiftc -target arm64-apple-macosx14.0 -swift-version 5 -module-cache-path "$PWD/build/modules" Source/{Engine,Music,Cover}.swift Tests/Smoke.swift -o "$t/smoke"
"$t/smoke" "$t"
