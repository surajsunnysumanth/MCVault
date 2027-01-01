#!/bin/bash
# Build the tools that read iPhones and ship inside MCVault, from libimobiledevice's own releases, unchanged.
#
#   scripts/build-iphone-tools.sh
#
# Writes build/iphone/{afcclient,idevice_id,ideviceinfo,LICENSES.txt,BUILD.txt}, which scripts/bundle-app.sh puts in the app.
# Needs the archives named below in build/iphone/source, from https://github.com/libimobiledevice and
# https://github.com/Mbed-TLS/mbedtls. They have to be published wherever the app is: this script also packs them into
# build/iphone/libimobiledevice-1.4.0-source.tar, to attach to the same release.
#
# Everything is linked in, so the tools need nothing but macOS.
set -euo pipefail

cd "$(dirname "$0")/.."
SELF="$(pwd)/scripts/build-iphone-tools.sh"
OUT="$(pwd)/build/iphone"
SRC="$OUT/source"
ARCHIVES="mbedtls-3.6.8 bc54b818e87f49c0b3281dd85d24adaede0e63b4e822e3fbd49c005a38b9595b
libplist-2.9.1 6ce6f44bcf2127399c3613ecdb79691f3ec71692ce8e8938f1bee9420b8bd355
libimobiledevice-glue-1.4.0 45904c8efa24e94f2dec1a13bb157daf894c76719d791b9ec12767eb1487a23b
libusbmuxd-2.1.1 5546f1aba1c3d1812c2b47d976312d00547d1044b84b6a461323c621f396efce
libtatsu-1.2.0 db7aa8129d942ab176391eb8e175f7bf514fedf738adf7a757e85025bbf28796
libimobiledevice-1.4.0 23cc0077e221c7d991bd0eb02150a0d49199bcca1ddf059edccee9ffd914939d"
TOOLS="afcclient idevice_id ideviceinfo"

# Not under $HOME: paths are compiled in.
WORK="$(mktemp -d /tmp/mcvault-iphone.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT
while read -r name sha; do
    [ "$(shasum -a 256 "$SRC/$name.tar.bz2" | cut -d' ' -f1)" = "$sha" ] || { echo "✗ $name.tar.bz2 is not the published file"; exit 1; }
    tar -xjf "$SRC/$name.tar.bz2" -C "$WORK"
done <<< "$ARCHIVES"

P="$WORK/prefix"
export MACOSX_DEPLOYMENT_TARGET=14.0
export CFLAGS="-O2 -arch arm64" LDFLAGS="-arch arm64"
# Only what is built here may be found, never Homebrew's copies, which are made for this Mac's macOS.
export PKG_CONFIG_LIBDIR="$P/lib/pkgconfig" PKG_CONFIG_PATH=""
LOG="$OUT/build.log"; : > "$LOG"
step() { echo "• $1"; }
fail() { tail -25 "$LOG"; echo "✗ $1"; exit 1; }

step mbedtls
(cd "$WORK/mbedtls-3.6.8" && nice -n 10 make -j 6 lib && mkdir -p "$P/lib/pkgconfig" "$P/include" && cp library/*.a "$P/lib/" \
    && cp -R include/mbedtls include/psa "$P/include/") >> "$LOG" 2>&1 || fail mbedtls
# macOS has libcurl, without a file that says so to pkg-config.
printf 'Name: libcurl\nDescription: macOS\nVersion: 8.0.0\nLibs: -lcurl\n' > "$P/lib/pkgconfig/libcurl.pc"

build() {
    local name=$1; shift
    step "$name"
    (cd "$WORK/$name" && ./configure --prefix="$P" --disable-shared --enable-static --disable-dependency-tracking "$@" \
        && nice -n 10 make -j 6 && make install) >> "$LOG" 2>&1 || fail "$name"
}
build libplist-2.9.1 --without-cython --without-tools
build libimobiledevice-glue-1.4.0
build libusbmuxd-2.1.1
build libtatsu-1.2.0
# CPPFLAGS as well: the two small libraries inside it do not get the first one.
export mbedtls_INCLUDES="$P/include" mbedtls_LIBDIR="$P/lib" CPPFLAGS="-I$P/include"
build libimobiledevice-1.4.0 --without-cython --with-mbedtls --without-openssl --without-readline

for t in $TOOLS; do
    cp "$P/bin/$t" "$OUT/$t"
    strip "$OUT/$t"
    codesign -f -s - "$OUT/$t" 2>> "$LOG"
    ! strings "$OUT/$t" | grep -q "$HOME" || { echo "✗ $t names $HOME"; exit 1; }
    ! otool -L "$OUT/$t" | tail -n +2 | grep -qvE "^[[:space:]]+(/usr/lib|/System)/" || { echo "✗ $t needs a library from outside macOS"; exit 1; }
    vtool -show-build "$OUT/$t" | grep -q "minos 14.0" || { echo "✗ $t does not run on macOS 14"; exit 1; }
done

{
    for f in libimobiledevice-1.4.0/COPYING libimobiledevice-1.4.0/COPYING.LESSER mbedtls-3.6.8/LICENSE \
             libimobiledevice-1.4.0/3rd_party/README.md libimobiledevice-1.4.0/3rd_party/ed25519/README.md \
             libimobiledevice-1.4.0/3rd_party/libsrp6a-sha512/README.md; do
        printf '======== %s ========\n\n' "$f"; cat "$WORK/$f"; printf '\n\n'
    done
} > "$OUT/LICENSES.txt"
{
    echo "$TOOLS: from libimobiledevice 1.4.0, unchanged, by the libimobiledevice developers. Separate programs that"
    echo "MCVault runs, under the GNU Lesser General Public License, version 2.1 or later. Mbed TLS, linked in, is under the Apache"
    echo "License 2.0 or the GNU GPL, version 2 or later."
    echo
    echo "Source: libimobiledevice-1.4.0-source.tar, on the same release page as this app. SHA-256 of each archive in it:"
    echo "$ARCHIVES"
    echo
    echo "Built with the build-iphone-tools.sh in that file."
} > "$OUT/BUILD.txt"
cp "$SELF" "$SRC/build-iphone-tools.sh"
COPYFILE_DISABLE=1 tar --no-xattrs --uid 0 --gid 0 --uname "" --gname "" -cf "$OUT/libimobiledevice-1.4.0-source.tar" -C "$SRC" \
    build-iphone-tools.sh $(while read -r name _; do echo "$name.tar.bz2"; done <<< "$ARCHIVES")
echo "• done: $OUT"
