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
VERSION="0.2.0"
BUILD_NUMBER=$(git rev-list --count HEAD 2>/dev/null || echo 1)
DEST="$ROOT/build/$APP_NAME.app"

echo "• release build"
swift build -c release

echo "• assembling $DEST"
rm -rf "$DEST"
mkdir -p "$DEST/Contents/MacOS" "$DEST/Contents/Resources"
cp "$ROOT/.build/release/MCVaultApp" "$DEST/Contents/MacOS/$APP_NAME"
cp "$ROOT/Resources/AppIcon.icns" "$DEST/Contents/Resources/AppIcon.icns"
# The MotionCam lockup for the inspector's attribution, used unmodified; without it the plate says
# "MotionCam" in plain text.
if [ -f "$ROOT/brand/lockup-horizontal.png" ]; then
    cp "$ROOT/brand/lockup-horizontal.png" "$DEST/Contents/Resources/lockup-horizontal.png"
fi
printf 'APPL????' > "$DEST/Contents/PkgInfo"

cat > "$DEST/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>            <string>en</string>
	<key>CFBundleDisplayName</key>                  <string>$APP_NAME</string>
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
</dict>
</plist>
PLIST

# Ad-hoc signature: enough for the app to launch without a Gatekeeper complaint on the machine
# that built it, and stable enough for macOS to keep seeing one app rather than a new stranger
# each rebuild when it asks about disk access.
echo "• signing (ad-hoc)"
codesign --force --sign - --timestamp=none "$DEST" 2>&1 | sed 's/^/    /'
codesign --verify --strict "$DEST" && echo "    signature ok"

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
