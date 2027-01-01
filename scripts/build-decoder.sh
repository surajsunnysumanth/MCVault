#!/bin/sh
# Build the decoder that ships inside MCVault: mcraw4vulkan 0.9.8 with our changes (GPL-3.0-or-later).
#
#   scripts/build-decoder.sh
#
# Writes build/decoder/mcraw4vulkan.app, which scripts/bundle-app.sh puts in the app, and beside it the source
# archive. GPLv3 requires that archive to be published wherever the app is: attach it to the same release.
#
#   MCRAW4VULKAN_SOURCE  our changed source, a clean git checkout (default ../mcraw4vulkan)
#   MCRAW4VULKAN_BASE    the official 0.9.8 app, unchanged: its libraries, licences and other programs are used as they are
#   MCRAW4VULKAN_TEST    a folder to build a test copy into instead. Takes uncommitted changes, makes no source
#                        archive, and is never for a release
set -eu

cd "$(dirname "$0")/.."
ROOT=$(pwd)
VERSION="0.9.8-mcvault.2"
SOURCE=$(cd "${MCRAW4VULKAN_SOURCE:-$ROOT/../mcraw4vulkan}" && pwd)
BASE="${MCRAW4VULKAN_BASE:-$ROOT/build/decoder-base/mcraw4vulkan-0.9.8.app}"
OUT="${MCRAW4VULKAN_TEST:-$ROOT/build/decoder}"
APP="$OUT/mcraw4vulkan.app"

# The program and the published source have to be the same thing.
[ -n "${MCRAW4VULKAN_TEST:-}" ] || [ -z "$(git -C "$SOURCE" status --porcelain)" ] || { echo "✗ $SOURCE has uncommitted changes"; exit 1; }
grep -q "$VERSION" "$SOURCE/MODIFICATIONS.md" || { echo "✗ MODIFICATIONS.md does not name $VERSION"; exit 1; }
codesign --verify --deep --strict "$BASE" || { echo "✗ $BASE is not the official app as published"; exit 1; }
COMMIT=$(git -C "$SOURCE" rev-parse HEAD)

echo "• building $VERSION"
# The remaps keep this Mac's folder names, and so the user name, out of a program that is published.
FRAMEWORKS="$BASE/Contents/Frameworks"
(cd "$SOURCE" && RUSTFLAGS="-C link-arg=-F$FRAMEWORKS -C link-arg=-Wl,-rpath,@loader_path/../Frameworks \
--remap-path-prefix=$SOURCE=mcraw4vulkan --remap-path-prefix=$HOME=home" \
    nice -n 10 cargo build --release --locked -p mcraw4vulkan -j 6 --target-dir target-bundle)

echo "• assembling $APP"
mkdir -p "$OUT"
rm -rf "$APP"
ditto "$BASE" "$APP"
cp "$SOURCE/target-bundle/release/mcraw4vulkan" "$APP/Contents/Helpers/mcraw4vulkan-macos"
# -S -x: debug symbols name folders too.
strip -S -x "$APP/Contents/Helpers/mcraw4vulkan-macos"
if strings -a "$APP/Contents/Helpers/mcraw4vulkan-macos" | grep -q "$HOME"; then
    echo "✗ the decoder still contains $HOME"; exit 1
fi
RESOURCES="$APP/Contents/Resources"
cp "$SOURCE/MODIFICATIONS.md" "$RESOURCES/legal/MODIFICATIONS.md"
echo "Serves many clips from one mount: mcraw4vulkan dng library" > "$RESOURCES/mcvault-library-mount"
echo "Mounts without macFUSE: mcraw4vulkan dng library --nfs" > "$RESOURCES/mcvault-nfs-mount"
{
    echo "Modified version $VERSION, made for MCVault. Not an official release: see legal/MODIFICATIONS.md."
    echo "Contents/Helpers/mcraw4vulkan-macos is changed and is arm64 only. Everything else is as in the official 0.9.8."
    echo "Source: mcraw4vulkan-$VERSION-source.tar.gz, on the MCVault release page."
    echo
    cat "$BASE/Contents/Resources/README.txt"
} > "$RESOURCES/README.txt"
{
    echo "modified_version=$VERSION"
    echo "modified_source_commit=$COMMIT"
    echo "modified_programs=Contents/Helpers/mcraw4vulkan-macos (arm64)"
    echo "# The rest describes the official app this was made from."
    cat "$BASE/Contents/Resources/build-info.txt"
} > "$RESOURCES/build-info.txt"
plutil -replace CFBundleShortVersionString -string "$VERSION" "$APP/Contents/Info.plist"

codesign --force --sign - --timestamp=none "$APP/Contents/Helpers/mcraw4vulkan-macos" 2>&1 | sed 's/^/    /'
codesign --force --sign - --timestamp=none "$APP" 2>&1 | sed 's/^/    /'
codesign --verify --deep --strict "$APP" && echo "    signature ok"

[ -z "${MCRAW4VULKAN_TEST:-}" ] || { echo "• test copy, without a source archive: $OUT"; exit 0; }

echo "• source archive"
rm -f "$OUT"/mcraw4vulkan-*-source.tar.gz
git -C "$SOURCE" archive --format=tar.gz --prefix="mcraw4vulkan-$VERSION/" \
    -o "$OUT/mcraw4vulkan-$VERSION-source.tar.gz" "$COMMIT"
echo "• done: $OUT"
