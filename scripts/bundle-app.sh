#!/bin/sh
# Build MCVault.app — a real, double-clickable bundle.
#
# `swift build` produces a bare executable: Finder cannot launch it, it has no Dock identity and
# it cannot own a window of its own. This wraps the release binary in the bundle macOS expects,
# signs it ad-hoc so the signature is valid and TCC can remember the grants, and installs it.
#
#   scripts/bundle-app.sh              build + install into /Applications
#   scripts/bundle-app.sh --no-install build into ./build only
#
# Rebuild after changing code and re-run this; the installed copy is replaced in place, so
# Launchpad and the Dock keep pointing at the same app.
set -eu

cd "$(dirname "$0")/.."
ROOT=$(pwd)
APP_NAME="MCVault"
BUNDLE_ID="co.nocturnalsun.mcvault"
VERSION="0.9.0"
BUILD_NUMBER=$(git rev-list --count HEAD 2>/dev/null || echo 1)
DEST="$ROOT/build/$APP_NAME.app"
# A test build: MCVAULT_TEST_NAME gives it its own name in ./build. Never installed.
if [ -n "${MCVAULT_TEST_NAME:-}" ]; then
    DEST="$ROOT/build/$MCVAULT_TEST_NAME.app"
    set -- --no-install
fi

echo "• release build"
swift build -c release

echo "• assembling $DEST"
rm -rf "$DEST"
mkdir -p "$DEST/Contents/MacOS" "$DEST/Contents/Resources"
cp "$ROOT/.build/release/MCVaultApp" "$DEST/Contents/MacOS/$APP_NAME"
# The separate process that runs the film plug-in, so that a crash in it leaves the app open.
mkdir -p "$DEST/Contents/Helpers" "$DEST/Contents/Resources"
cp "$ROOT/.build/release/mcvault-ofx" "$DEST/Contents/Helpers/mcvault-ofx"
cp "$ROOT/Sources/mcvault-ofx/openfx/LICENSE" "$DEST/Contents/Resources/openfx-LICENSE"
cp "$ROOT/Resources/AppIcon.icns" "$DEST/Contents/Resources/AppIcon.icns"
# The MotionCam lockup for the inspector's attribution, used unmodified; without it the plate says
# "MotionCam" in plain text.
if [ -f "$ROOT/brand/lockup-horizontal.png" ]; then
    cp "$ROOT/brand/lockup-horizontal.png" "$DEST/Contents/Resources/lockup-horizontal.png"
fi
# MLV support is a separate GPL-3 binary, never linked into the app. It lives beside the executable so
# `MLV.helperURL()` finds one path in both the bundle and a development build. Override with MLVHELPER
# when the helper is built somewhere else.
HELPER="${MLVHELPER:-$ROOT/../mlvhelper/mlvhelper}"
if [ -x "$HELPER" ]; then
    mkdir -p "$DEST/Contents/Helpers"
    cp "$HELPER" "$DEST/Contents/Helpers/mlvhelper"
    # The licence is data, not code: inside Helpers it trips codesign's nested-code validation,
    # so it travels in Resources beside the app's other assets.
    [ -f "$(dirname "$HELPER")/LICENSE" ] && cp "$(dirname "$HELPER")/LICENSE" \
        "$DEST/Contents/Resources/mlvhelper-LICENSE"
else
    echo "• note: mlvhelper not found at $HELPER — MLV clips will ask for it"
fi
# The Resolve helper is data run by Resolve's own interpreter, so it lives in Resources rather than beside
# the executable.
if [ -f "$ROOT/Resources/resolve/mcvault_send.py" ]; then
    mkdir -p "$DEST/Contents/Resources/resolve"
    cp "$ROOT/Resources/resolve/mcvault_send.py" "$ROOT/Resources/resolve/mcraw_ofx.drx" "$DEST/Contents/Resources/resolve/"
fi
# The decoder is a separate GPL-3 program, never linked into the app. scripts/build-decoder.sh makes it, with the
# source archive that has to be on the same release page. Override with MCVAULT_BUNDLED_ENGINE.
ENGINE="${MCVAULT_BUNDLED_ENGINE:-$ROOT/build/decoder/mcraw4vulkan.app}"
if [ -d "$ENGINE" ]; then
    mkdir -p "$DEST/Contents/Resources/Engine"
    ditto "$ENGINE" "$DEST/Contents/Resources/Engine/mcraw4vulkan.app"
else
    echo "• note: no decoder at $ENGINE — this copy will offer to install the official one. Not for a release."
fi
# ffmpeg and ffprobe, separate programs under the LGPL, built by scripts/build-ffmpeg.sh. Their source archive has to be on
# the same release page.
if [ -x "$ROOT/build/ffmpeg/ffmpeg" ] && [ -x "$ROOT/build/ffmpeg/ffprobe" ]; then
    cp "$ROOT/build/ffmpeg/ffmpeg" "$ROOT/build/ffmpeg/ffprobe" "$DEST/Contents/Helpers/"
    cp "$ROOT/build/ffmpeg/LICENSE.txt" "$DEST/Contents/Resources/ffmpeg-LICENSE.txt"
    cp "$ROOT/build/ffmpeg/BUILD.txt" "$DEST/Contents/Resources/ffmpeg-BUILD.txt"
else
    echo "• note: no ffmpeg in build/ffmpeg — this copy will offer to install it. Not for a release."
fi
# The programs that read iPhones, under the LGPL, built by scripts/build-iphone-tools.sh. Their source goes on the release page too.
if [ -x "$ROOT/build/iphone/afcclient" ] && [ -x "$ROOT/build/iphone/idevice_id" ] && [ -x "$ROOT/build/iphone/ideviceinfo" ]; then
    cp "$ROOT/build/iphone/afcclient" "$ROOT/build/iphone/idevice_id" "$ROOT/build/iphone/ideviceinfo" "$DEST/Contents/Helpers/"
    cp "$ROOT/build/iphone/LICENSES.txt" "$DEST/Contents/Resources/libimobiledevice-LICENSES.txt"
    cp "$ROOT/build/iphone/BUILD.txt" "$DEST/Contents/Resources/libimobiledevice-BUILD.txt"
else
    echo "• note: no iPhone tools in build/iphone — this copy reads iPhones only with Homebrew's libimobiledevice. Not for a release."
fi
cp "$ROOT/THIRD-PARTY-NOTICES.md" "$DEST/Contents/Resources/THIRD-PARTY-NOTICES.md"
# Every program inside has to run where the app does. A helper built with no target takes this Mac's own version; for
# mlvhelper, build with MACOSX_DEPLOYMENT_TARGET=14.0 make.
find "$DEST" -type f -perm -u+x | while read -r f; do
    otool -l "$f" 2>/dev/null | awk '$1 == "minos" { print $2 }' | while read -r v; do
        [ "${v%%.*}" -le 14 ] || { echo "✗ $f needs macOS $v; MCVault promises 14"; exit 1; }
    done || exit 1
done
printf 'APPL????' > "$DEST/Contents/PkgInfo"

cat > "$DEST/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>            <string>en</string>
	<key>CFBundleDisplayName</key>                  <string>${MCVAULT_TEST_NAME:-$APP_NAME}</string>
	<key>CFBundleExecutable</key>                   <string>$APP_NAME</string>
	<key>CFBundleIconFile</key>                     <string>AppIcon</string>
	<key>CFBundleIdentifier</key>                   <string>$BUNDLE_ID</string>
	<key>CFBundleInfoDictionaryVersion</key>        <string>6.0</string>
	<key>CFBundleName</key>                         <string>$APP_NAME</string>
	<key>CFBundlePackageType</key>                  <string>APPL</string>
	<key>CFBundleShortVersionString</key>           <string>$VERSION</string>
	<key>CFBundleVersion</key>                      <string>$BUILD_NUMBER</string>
	<key>LSApplicationCategoryType</key>            <string>public.app-category.video</string>
	<key>LSMinimumSystemVersion</key>               <string>14.0</string>
	<key>NSHighResolutionCapable</key>              <true/>
	<key>NSPrincipalClass</key>                     <string>NSApplication</string>
	<key>NSHumanReadableCopyright</key>             <string>MCVault</string>
	<key>NSLocalNetworkUsageDescription</key>       <string>MCVault finds Android phones with Wireless debugging on, so it can pair with them and copy their recordings over Wi-Fi.</string>
	<key>NSNetworkVolumesUsageDescription</key>     <string>MCVault puts your RAW clips on a drive of its own as DNG frames, for Resolve and other apps to read. macOS counts it as a network volume. The files stay on this Mac.</string>
	<key>NSBonjourServices</key>
	<array>
		<string>_adb-tls-pairing._tcp</string>
		<string>_adb-tls-connect._tcp</string>
		<string>_adb._tcp</string>
	</array>
</dict>
</plist>
PLIST

# Ad-hoc signature: enough for the app to launch without a Gatekeeper complaint on the machine
# that built it, and stable enough for macOS to keep seeing one app rather than a new stranger
# each rebuild when it asks about disk access.
# The debug notes name every source file by its full path on this Mac; nothing at run time reads them.
strip -S "$DEST/Contents/MacOS/$APP_NAME" "$DEST/Contents/Helpers/mcvault-ofx"
echo "• signing (ad-hoc)"
# A helper executable is nested code: sign it first, then the bundle that seals it.
for f in "$DEST"/Contents/Helpers/*; do
    codesign --force --sign - --timestamp=none "$f" 2>&1 | sed 's/^/    /'
done
codesign --force --sign - --timestamp=none "$DEST" 2>&1 | sed 's/^/    /'
codesign --verify --deep --strict "$DEST" && echo "    signature ok"

if [ "${1:-}" != "--no-install" ]; then
    TARGET="/Applications/$APP_NAME.app"
    echo "• installing to $TARGET"
    if [ -w /Applications ]; then
        rm -rf "$TARGET"
        cp -R "$DEST" "$TARGET"
    else
        TARGET="$HOME/Applications/$APP_NAME.app"
        mkdir -p "$HOME/Applications"
        rm -rf "$TARGET"
        cp -R "$DEST" "$TARGET"
    fi
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
        -f "$TARGET" 2>/dev/null || true
    echo "• done: $TARGET"
else
    echo "• done: $DEST"
fi
