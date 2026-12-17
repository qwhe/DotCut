#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(plutil -extract CFBundleShortVersionString raw Source/Info.plist)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
app="build/Dot Cut.app"
codesign --verify --strict "$app"
[[ $(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist") == "$version" ]]
mkdir -p dist
out="DotCut-$version-Mac.zip"
stage=$(mktemp -d "$PWD/build/zip.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/DotCut"
ditto "$app" "$stage/DotCut/Dot Cut.app"
cp LICENSE README.md README.en.md "$stage/DotCut/"
mkdir "$stage/DotCut/docs"
cp docs/banner.png "$stage/DotCut/docs/"
(cd "$stage"; /usr/bin/zip -Xqr "$out" DotCut)
unzip -tq "$stage/$out"
ditto -x -k "$stage/$out" "$stage/check"
codesign --verify --strict "$stage/check/DotCut/Dot Cut.app"
mv "$stage/$out" dist/
(cd dist && shasum -a 256 "$out" > "$out.sha256")
