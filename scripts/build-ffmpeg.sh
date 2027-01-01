#!/bin/sh
# Build the ffmpeg and ffprobe that ship inside MCVault, from FFmpeg's own 9.1 release, unchanged.
#
#   scripts/build-ffmpeg.sh
#
# Writes build/ffmpeg/{ffmpeg,ffprobe,LICENSE.txt,BUILD.txt}, which scripts/bundle-app.sh puts in the app. Needs
# build/ffmpeg/ffmpeg-9.1.tar.xz from https://ffmpeg.org/releases/. That file has to be published wherever the app is:
# attach it to the same release.
#
# No GPL part and no outside library, so the LGPL 2.1 applies and that one archive is the whole source. It reads everything
# FFmpeg can by itself, and writes only what MCVault asks for. AV1 would need an outside library, so it is not read.
set -eu

cd "$(dirname "$0")/.."
VERSION="9.1"
SHA256="1a4d394ae63d190a526cd052eb4415c156b5c5e2df37efab41a7de0b8fde2433"
OUT="$(pwd)/build/ffmpeg"
ARCHIVE="$OUT/ffmpeg-$VERSION.tar.xz"

[ "$(shasum -a 256 "$ARCHIVE" | cut -d' ' -f1)" = "$SHA256" ] || { echo "✗ $ARCHIVE is not FFmpeg $VERSION as published"; exit 1; }
rm -rf "$OUT/src"
mkdir -p "$OUT/src"
tar -xJf "$ARCHIVE" -C "$OUT/src" --strip-components 1
cd "$OUT/src"

echo "• building ffmpeg $VERSION"
set -- --prefix=/ffmpeg --disable-autodetect --disable-doc --disable-debug --disable-network --disable-devices \
    --disable-ffplay --disable-encoders --disable-muxers --disable-protocols \
    --enable-indev=lavfi --enable-protocol=file,pipe --enable-zlib --enable-videotoolbox --enable-audiotoolbox \
    --enable-encoder=aac,pcm_s16le,pcm_s24le,rawvideo,wrapped_avframe,mjpeg,png,prores_videotoolbox,hevc_videotoolbox,h264_videotoolbox \
    --enable-muxer=rawvideo,wav,mov,mp4,ipod,image2,image2pipe,mjpeg,null \
    --extra-cflags=-mmacosx-version-min=14.0 --extra-ldflags=-mmacosx-version-min=14.0
./configure "$@" > "$OUT/configure.log" 2>&1 || { tail -20 "$OUT/configure.log"; exit 1; }
nice -n 10 make -j 6 ffmpeg ffprobe > "$OUT/make.log" 2>&1 || { tail -20 "$OUT/make.log"; exit 1; }

cp ffmpeg ffprobe "$OUT/"
cp COPYING.LGPLv2.1 "$OUT/LICENSE.txt"
cat > "$OUT/BUILD.txt" <<TXT
FFmpeg $VERSION, unchanged, by the FFmpeg developers, under the GNU Lesser General Public License, version 2.1 or later.

Source: ffmpeg-$VERSION.tar.xz, on the same release page as this app, and at https://ffmpeg.org/releases/
SHA-256: $SHA256

Built with:
./configure $*
make ffmpeg ffprobe
TXT
# Neither may carry a GPL part, or this Mac's folder names.
"$OUT/ffmpeg" -hide_banner -L | grep -q "GNU Lesser General Public" || { echo "✗ not an LGPL build"; exit 1; }
for f in ffmpeg ffprobe; do
    ! strings "$OUT/$f" | grep -q "$HOME" || { echo "✗ $f names $HOME"; exit 1; }
    ! otool -L "$OUT/$f" | tail -n +2 | grep -qvE "^[[:space:]]+(/usr/lib|/System)/" || { echo "✗ $f needs a library from outside macOS"; exit 1; }
done
cd "$OUT"
rm -rf "$OUT/src"
echo "• done: $OUT"
