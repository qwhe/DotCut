#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="build/Dot Cut.app"
helpers="$app/Contents/Helpers"
docs="$app/Contents/Resources/ThirdParty"
mkdir -p "$helpers" "$docs"
cp Sources/{ffmpeg-8.1.4.tar.xz,ffmpeg-8.1.4.tar.xz.asc,x264.tar.gz,rebuild.sh} "$docs/"
cp Sources/work/ffmpeg-8.1.4/{LICENSE.md,COPYING.GPLv2,COPYING.LGPLv2.1} "$docs/"
cp Sources/work/x264-*/COPYING "$docs/x264-COPYING"
cp NOTICE.txt "$docs/"
(cd "$docs" && shasum -a 256 *.xz *.gz rebuild.sh > SHA256SUMS)
for tool in ffmpeg ffprobe; do
  cp "Sources/work/$tool" "$helpers/"
  codesign --force --options runtime --sign - --timestamp=none "$helpers/$tool"
  codesign --verify --strict "$helpers/$tool"
  "$helpers/$tool" -version > "$docs/$tool-version.txt"
  otool -L "$helpers/$tool" | tail -n +2 | awk '{print $1}' > "$docs/$tool-dependencies.txt"
  if grep -vE '^(/usr/lib/|/System/Library/)' "$docs/$tool-dependencies.txt"; then exit 2; fi
  if grep -E '/Users/|--enable-nonfree' "$docs/$tool-version.txt"; then exit 3; fi
done
"$helpers/ffmpeg" -hide_banner -L > "$docs/FFmpeg-license.txt" 2>&1
codesign --force --options runtime --sign - --timestamp=none "$app"
codesign --verify --deep --strict --verbose=2 "$app"
