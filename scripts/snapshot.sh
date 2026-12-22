#!/bin/sh
# Render the real app offscreen to PNGs, for comparison against design/screens/. Never opens a window.
#
#   scripts/snapshot.sh <out-dir> [view ...]        views: list grid calendar phone sidebar (default: all)
#   APPEARANCES="dark" scripts/snapshot.sh /tmp/s   only one appearance (default: "dark light")
#   SNAPSHOT_ARGS="--tile 110" scripts/snapshot.sh /tmp/s grid      extra flags (--tile <pt>, --day <yyyy-MM-dd>,
#                                                                   --offline <vol>, --destination <dir>, --batch 12:7,
#                                                                   --jobs refresh,posters,moved,notice, --select <n>)
#
# The debug binary is wrapped in a throwaway bundle under .build/snapshot/ — never installed, never
# registered, never `open`ed — only so that `NSImage(named: applicationIconName)` finds AppIcon.icns
# and the sidebar shows the mark the shipped app shows. The bundle has its own identifier, so the
# snapshot reads default preferences rather than the live app's, and two runs differ only where the
# catalogue does.
#
# With no phone attached, `phone` renders a scripted one: scripts/fakeadb/adb over a scratch folder
# of empty .mcraw files. SNAPSHOT_FAKE_PHONE=1 uses the scripted one even when a real phone is attached (on
# the cable or over Wi-Fi). Set SNAPSHOT_REAL_PHONE=1 to require a real one instead, and SNAPSHOT_ROOTS=both to
# give the scripted phone a DCIM/MotionCam folder beside Documents/MotionCam.
set -eu
cd "$(dirname "$0")/.."
ROOT=$(pwd)
OUT=${1:?usage: scripts/snapshot.sh <out-dir> [view ...]}
shift
VIEWS=${*:-list grid calendar phone sidebar}
APPEARANCES=${APPEARANCES:-dark light}
mkdir -p "$OUT"

swift build --product MCVaultApp >/dev/null
BIN="$(swift build --show-bin-path)/MCVaultApp"
APP="$ROOT/.build/snapshot/MCVault.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/MCVault"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
# The MotionCam lockup for the inspector's attribution, used unmodified; without it the plate says
# "MotionCam" in plain text.
if [ -f "$ROOT/brand/lockup-horizontal.png" ]; then
    cp "$ROOT/brand/lockup-horizontal.png" "$APP/Contents/Resources/lockup-horizontal.png"
fi
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
	<key>CFBundleExecutable</key><string>MCVault</string>
	<key>CFBundleIconFile</key><string>AppIcon</string>
	<key>CFBundleIdentifier</key><string>co.nocturnalsun.mcvault.snapshot</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>LSUIElement</key><true/>
</dict></plist>
PLIST

# Screen 5's folder: the same 21 names and sizes, as sparse files (no disk is used; `stat` reports the size).
fake_phone() {
    PHONE=$(mktemp -d /tmp/mcvault-snapshot-phone-XXXX)
    SRC="$PHONE/sdcard/Documents/MotionCam"
    mkdir -p "$SRC"
    while read -r name bytes; do
        mkfile -n "$bytes" "$SRC/$name"
    done <<CLIPS
261121_152221_VIDEO_117mm.mcraw 685100000
261121_151539_VIDEO_117mm.mcraw 1147300000
261121_151534_VIDEO_117mm.mcraw 384800000
261121_151521_VIDEO_117mm.mcraw 1268500000
261121_151403_VIDEO_63mm.mcraw 403900000
261121_150551_VIDEO_63mm.mcraw 1427800000
261121_150011_VIDEO_117mm.mcraw 767900000
261121_150000_VIDEO_117mm.mcraw 980200000
261121_145434_VIDEO_117mm.mcraw 952700000
261121_144828_VIDEO_63mm.mcraw 930000000
261121_142718_VIDEO_63mm.mcraw 992900000
261121_142038_VIDEO_117mm.mcraw 1287000000
261121_141929_VIDEO_117mm.mcraw 1885100000
261121_141919_VIDEO_117mm.mcraw 1156500000
261121_141536_VIDEO_117mm.mcraw 1083000000
261121_135946_VIDEO_63mm.mcraw 1269300000
261121_134830_VIDEO_63mm.mcraw 863100000
261121_134821_VIDEO_63mm.mcraw 1338000000
261121_134743_VIDEO_63mm.mcraw 1176900000
261121_134306_VIDEO_63mm.mcraw 1018900000
261121_134019_VIDEO_117mm.mcraw 2164800000
CLIPS
    # SNAPSHOT_ROOTS=both: a second MotionCam folder as well, as a current phone has it — DirectLog movies
    # in DCIM/MotionCam (with a still MotionCam also writes there, which is not a recording) beside the MCRAW
    # clips in Documents/MotionCam. The page then opens on both together.
    if [ "${SNAPSHOT_ROOTS:-}" = both ]; then
        DC="$PHONE/sdcard/DCIM/MotionCam"
        mkdir -p "$DC/Trip"
        while read -r name bytes; do
            mkfile -n "$bytes" "$DC/$name"
        done <<MOVS
261121_160512_VIDEO_23mm_LogC3_ARRI-WG3.mov 512300000
261121_161044_VIDEO_70mm_LogC3_ARRI-WG3.mov 688100000
261121_162208_VIDEO_117mm_LogC3_ARRI-WG3.mov 401700000
261121_162300.dng 24100000
Trip/261120_090010_VIDEO_23mm_LogC3_ARRI-WG3.mov 312400000
MOVS
    fi
    find "$PHONE" -exec touch -t 202611211340 {} +
    # SNAPSHOT_RECEIPT=1: one earlier Offload receipt from this phone (two clips, 21 Nov), for the
    # receipts card with no batch running. Written into the scratch folder only.
    if [ -n "${SNAPSHOT_RECEIPT:-}" ]; then
        mkdir -p "$PHONE/receipts"
        cat > "$PHONE/receipts/20261121T094500Z-R5CY71ABCDE.json" <<'JSON'
{"version":1,"createdAt":"2026-11-21T09:45:00Z","finishedAt":"2026-11-21T09:47:10Z",
 "serial":"R5CY71ABCDE","model":"Galaxy_S25_Ultra","source":"/sdcard/Documents/MotionCam",
 "destination":"/Volumes/STUDIO/20261121","mode":"offload","hashVerified":true,"stopped":false,
 "clips":[
  {"remotePath":"/sdcard/Documents/MotionCam/261121_131002_VIDEO_117mm.mcraw","localPath":"/Volumes/STUDIO/20261121/261121_131002_VIDEO_117mm.mcraw","size":812300000,"outcome":"copied","phoneDeleted":true},
  {"remotePath":"/sdcard/Documents/MotionCam/261121_131540_VIDEO_63mm.mcraw","localPath":"/Volumes/STUDIO/20261121/261121_131540_VIDEO_63mm.mcraw","size":640100000,"outcome":"copied","phoneDeleted":true}
 ]}
JSON
    fi
    echo "$PHONE"
}

for view in $VIEWS; do
    for appearance in $APPEARANCES; do
        png="$OUT/$view-$appearance.png"
        if [ "$view" = phone ] && [ -z "${SNAPSHOT_REAL_PHONE:-}" ] \
            && { [ -n "${SNAPSHOT_FAKE_PHONE:-}" ] || ! adb devices 2>/dev/null | grep -q 'device$'; }; then
            phone=$(fake_phone)
            # The scripted phone only: no real Android phone and no real iPhone is asked anything.
            # shellcheck disable=SC2086 # SNAPSHOT_ARGS is a list of flags
            MCVAULT_IDEVICE_DIR="$ROOT/scripts/fakeidevice" FAKE_IPHONE_ROOT= \
            MCVAULT_ADB="$ROOT/scripts/fakeadb/adb" FAKE_ADB_ROOT="$phone" FAKE_ADB_MODEL=Galaxy_S25_Ultra \
                FAKE_ADB_SERIAL=R5CY71ABCDE MCVAULT_RECEIPTS_DIR="$phone/receipts" \
                "$APP/Contents/MacOS/MCVault" --snapshot "$png" --view phone --appearance "$appearance" \
                ${SNAPSHOT_ARGS:-}
            rm -rf "$phone"
        else
            # shellcheck disable=SC2086 # SNAPSHOT_ARGS is a list of flags
            "$APP/Contents/MacOS/MCVault" --snapshot "$png" --view "$view" --appearance "$appearance" \
                ${SNAPSHOT_ARGS:-}
        fi
    done
done
