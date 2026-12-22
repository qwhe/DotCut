#!/bin/bash
set -euo pipefail
export MACOSX_DEPLOYMENT_TARGET=14.0
export PATH=/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin
export LC_ALL=C
cd "$(dirname "$0")"
root="$PWD"
mkdir -p work
cd work
tar xf ../x264.tar.gz
tar xf ../ffmpeg-8.1.4.tar.xz
cd x264-b35605ace3ddf7c1a5d67a2eb553f034aef41d55
./configure --prefix="$root/work/local" --enable-static --disable-cli --disable-opencl --enable-pic --disable-lavf --disable-swscale
make -j7
make install
cd ../ffmpeg-8.1.4
sed -i "" "s|^prefix=.*|prefix=../local|" ../local/lib/pkgconfig/x264.pc
export PKG_CONFIG_LIBDIR="$root/work/local/lib/pkgconfig"
./configure --disable-autodetect --disable-network --disable-doc --disable-debug --disable-ffplay --disable-avdevice --disable-shared --enable-static --enable-gpl --enable-libx264 --enable-videotoolbox --enable-audiotoolbox --enable-zlib --enable-bzlib --disable-protocols --enable-protocol=file,pipe,fd --pkg-config-flags=--static --extra-cflags=-mmacosx-version-min=14.0 --extra-ldflags=-mmacosx-version-min=14.0
make -j7 ffmpeg ffprobe
cp ffmpeg ffprobe "$root/work/"
