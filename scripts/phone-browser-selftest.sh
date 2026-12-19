#!/bin/bash
# Phone browser + Copy/Offload self-test. Drives the real `mcindex` binary against scripts/fakeadb/adb,
# which re-parses `adb shell` lines with sh the way a real adb does — so quoting, batching, md5 and
# delete ordering are exercised without a phone on the desk.
#
# Nothing here touches ~/.mcvault: the catalogue and receipts go to a temp folder.
# Run: ./scripts/phone-browser-selftest.sh
set -u
cd "$(dirname "$0")/.." || exit 1
CLI="$PWD/.build/release/mcindex"
[ -x "$CLI" ] || { echo "build first: swift build -c release"; exit 1; }

D=$(mktemp -d /tmp/mcvault-phone-XXXX)
trap '[ -n "${KEEP:-}" ] || rm -rf "$D"' EXIT
export MCVAULT_ADB="$PWD/scripts/fakeadb/adb"
# Never a real iPhone: no stand-in root, so none is attached.
export MCVAULT_IDEVICE_DIR="$PWD/scripts/fakeidevice"; unset FAKE_IPHONE_ROOT
export FAKE_ADB_ROOT="$D/phone"
export FAKE_ADB_LOG="$D/adb.log"
export MCVAULT_RECEIPTS_DIR="$D/receipts"
SRC="$FAKE_ADB_ROOT/sdcard/Documents/MotionCam"
R=/sdcard/Documents/MotionCam
mc() { "$CLI" "$@" --db "$D/catalog.db"; }

UNI="Ünïcode Café ☕"
mkdir -p "$SRC/Sub Folder" "$SRC/$UNI" "$SRC/Empty" "$FAKE_ADB_ROOT/sdcard/Many"
printf '%.0s7' {1..64} > "$SRC/a.mcraw"
printf '%.0s9' {1..32} > "$SRC/Sub Folder/take 2.mcraw"
printf '%.0s3' {1..48} > "$SRC/$UNI/clip – één.mcraw"
printf '%.0s1' {1..16} > "$SRC/it's quoted.mcraw"
echo notes > "$SRC/notes.txt"
echo jpg > "$SRC/a.jpg"
for i in $(seq -w 1 300); do printf 'x' > "$FAKE_ADB_ROOT/sdcard/Many/VID_$i.mcraw"; done
# Everything already on the phone was shot two days ago.
find "$FAKE_ADB_ROOT" -exec touch -t 202611210900 {} +

pass=0; fail=0
check() { if [ "$2" = "$3" ]; then echo "  ok   $1"; pass=$((pass+1)); else echo "  FAIL $1: expected [$3], got [$2]"; fail=$((fail+1)); fi; }
count() { grep -c -- "$1" "$FAKE_ADB_LOG" 2>/dev/null || true; }
clips_on_phone() { find "$SRC" -name '*.mcraw' | wc -l | tr -d ' '; }
newest_receipt() { ls -t "$MCVAULT_RECEIPTS_DIR"/*.json 2>/dev/null | head -1; }
rjson() { plutil -extract "$2" raw -o - "$1" 2>/dev/null; }
# Index of the first log line matching a pattern (for ordering checks); 0 if absent.
at() { grep -n -F -- "$1" "$FAKE_ADB_LOG" | head -1 | cut -d: -f1 | grep . || echo 0; }
# A path quoted the way the phone's shell must receive it (same rule as AndroidOffload.shQuote).
sq() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }

echo "folder listing (one batched stat per folder)"
# With no folder named, `phone ls` lists the first MotionCam folder discovery finds — here the only one.
check "no folder named: the discovered root" "$(mc phone ls | tail -1)" "3 folder(s), 2 clip(s) in $R"
: > "$FAKE_ADB_LOG"
out=$(mc phone ls "$R")
check "root: 3 folders, 2 clips" "$(echo "$out" | tail -1)" "3 folder(s), 2 clip(s) in $R"
check "size and name parsed" "$(echo "$out" | grep -c $'^F\t64\t2026-11-21 09:00\ta.mcraw$')" "1"
check "single quote in a name survives" "$(echo "$out" | grep -c $'^F\t16\t.*\tit\'s quoted.mcraw$')" "1"
check "unicode folder listed" "$(echo "$out" | grep -c $'^D\t-\t-\t'"$UNI"'$')" "1"
check "one adb shell call for the folder" "$(count '^shell ')" "1"
check "one on-device stat for all 7 entries" "$(grep '^stat-process' "$FAKE_ADB_LOG")" "stat-process files=7"

: > "$FAKE_ADB_LOG"
out=$(mc phone ls "$R/$UNI")
check "unicode + spaces in folder and file" "$(echo "$out" | grep -c $'^F\t48\t.*\tclip – één.mcraw$')" "1"
check "spaced folder: still one call" "$(count '^shell ')" "1"

: > "$FAKE_ADB_LOG"
out=$(mc phone ls /sdcard/Many)
check "300-file folder parsed" "$(echo "$out" | tail -1)" "0 folder(s), 300 clip(s) in /sdcard/Many"
check "300 files: one adb call" "$(count '^shell ')" "1"
check "300 files: one stat process" "$(grep '^stat-process' "$FAKE_ADB_LOG")" "stat-process files=300"

check "empty folder is empty, not an error" "$(mc phone ls "$R/Empty" | tail -1)" "0 folder(s), 0 clip(s) in $R/Empty"
out=$(mc phone ls "$R/Missing" 2>&1); st=$?
check "missing folder is an error" "$st:$(echo "$out" | grep -c 'No such file')" "1:1"

echo "storage"
check "free/total from df" "$(mc phone df)" "SM S938B: 185.36 GB free of 236.56 GB"

echo "copy leaves the phone untouched"
: > "$FAKE_ADB_LOG"
out=$(mc offload "$D/dest" --mode copy 2>&1)
check "4 copied" "$(echo "$out" | grep -o 'copied [0-9]*, skipped [0-9]*, failed [0-9]*')" "copied 4, skipped 0, failed 0"
check "recursive listing is one call" "$(count '^shell find ')" "1"
check "all 4 still on the phone" "$(clips_on_phone)" "4"
check "no rm issued" "$(count 'rm -f')" "0"
check "unicode path copied" "$([ -f "$D/dest/$UNI/clip – één.mcraw" ] && echo yes)" "yes"
check "quoted name copied" "$([ -f "$D/dest/it's quoted.mcraw" ] && echo yes)" "yes"
check "no .part files left" "$(find "$D/dest" -name '*.mcvault-part' | wc -l | tr -d ' ')" "0"
COPY_RECEIPT=$(newest_receipt)
check "receipt written" "$([ -f "$COPY_RECEIPT" ] && echo yes)" "yes"
check "receipt mode" "$(rjson "$COPY_RECEIPT" mode)" "copy"
check "receipt lists 4 clips" "$(rjson "$COPY_RECEIPT" clips)" "4"
check "receipt: nothing deleted" "$(grep -c '"phoneDeleted" : true' "$COPY_RECEIPT")" "0"
check "receipt serial + model" "$(rjson "$COPY_RECEIPT" serial)/$(rjson "$COPY_RECEIPT" model)" "FAKESERIAL/SM S938B"

echo "new since last receipt"
sleep 1
printf '%.0s5' {1..20} > "$SRC/new1.mcraw"
printf '%.0s6' {1..24} > "$SRC/Sub Folder/new2.mcraw"
touch "$SRC/a.mcraw"      # in the receipt; a bumped mtime alone must not make it new
out=$(mc phone new)
check "2 new (not the touched one)" "$(echo "$out" | head -1)" "2 new clips since $(date '+%-d %b')"
check "the right two" "$(echo "$out" | tail -2 | sed 's/^ *//' | tr '\n' '|')" "$R/Sub Folder/new2.mcraw|$R/new1.mcraw|"
check "no receipt for another serial" "$(FAKE_ADB_SERIAL=OTHER mc phone new | head -1)" "no receipt for OTHER yet — 6 clip(s) on the phone"

echo "free-space refusal"
: > "$FAKE_ADB_LOG"
nreceipts=$(ls "$MCVAULT_RECEIPTS_DIR" | wc -l | tr -d ' ')
out=$(MCVAULT_FREE_BYTES=100 mc offload "$D/dest-small" --mode offload 2>&1); st=$?
check "refused, exit 1" "$st" "1"
check "says how much is short" "$(echo "$out" | grep -o 'needs* [0-9]* bytes, 100 bytes free — [0-9]* bytes short')" "needs 204 bytes, 100 bytes free — 104 bytes short"
check "nothing pulled" "$(count '^pull ')" "0"
check "nothing deleted" "$(clips_on_phone)" "6"
check "no receipt for a refused batch" "$(ls "$MCVAULT_RECEIPTS_DIR" | wc -l | tr -d ' ')" "$nreceipts"

echo "offload: md5 on both sides, then delete; failures keep the phone copy"
: > "$FAKE_ADB_LOG"
# Into the Copy destination, so four files already exist locally. One file's md5 lies, one pull fails.
out=$(FAKE_ADB_CORRUPT_MD5="take 2" FAKE_ADB_FAIL_PULL="new1" mc offload "$D/dest" --mode offload 2>&1); st=$?
check "exit 1 on failures" "$st" "1"
check "4 copied, 2 failed" "$(echo "$out" | grep -o 'copied [0-9]*, skipped [0-9]*, failed [0-9]*')" "copied 4, skipped 0, failed 2"
check "4 removed from the phone" "$(echo "$out" | grep -o 'removed [0-9]* file')" "removed 4 file"
check "md5-mismatch file still on phone" "$([ -f "$SRC/Sub Folder/take 2.mcraw" ] && echo kept)" "kept"
check "failed-pull file still on phone" "$([ -f "$SRC/new1.mcraw" ] && echo kept)" "kept"
check "phone now holds exactly those 2" "$(clips_on_phone)" "2"
check "earlier local copy of the md5 failure untouched" "$([ -f "$D/dest/Sub Folder/take 2.mcraw" ] && echo kept)" "kept"
check "failed pull left no local file" "$([ -e "$D/dest/new1.mcraw" ] && echo present || echo absent)" "absent"
check "no .part files left" "$(find "$D/dest" -name '*.mcvault-part' | wc -l | tr -d ' ')" "0"
check "already-present files were re-pulled, not skipped" "$(count "^pull $R/a.mcraw")" "1"
ok_order=yes
for f in "a.mcraw" "it's quoted.mcraw" "$UNI/clip – één.mcraw" "Sub Folder/new2.mcraw"; do
  p=$(at "pull $R/$f"); m=$(at "md5sum $(sq "$R/$f")"); r=$(at "rm -f $(sq "$R/$f")")
  { [ "$p" -gt 0 ] && [ "$m" -gt "$p" ] && [ "$r" -gt "$m" ]; } || { ok_order="no ($f: pull@$p md5@$m rm@$r)"; }
done
check "each delete follows its own pull and md5" "$ok_order" "yes"
check "no rm for the md5 failure" "$(count "rm -f '$R/Sub Folder/take 2")" "0"
check "no rm for the failed pull" "$(count "rm -f '$R/new1")" "0"
OFF_RECEIPT=$(newest_receipt)
check "offload receipt mode" "$(rjson "$OFF_RECEIPT" mode)" "offload"
check "offload receipt: hash verified" "$(rjson "$OFF_RECEIPT" hashVerified)" "true"
check "offload receipt: 6 clips, 4 deleted" "$(rjson "$OFF_RECEIPT" clips)/$(grep -c '"phoneDeleted" : true' "$OFF_RECEIPT")" "6/4"
check "offload receipt: local md5 recorded" "$(rjson "$OFF_RECEIPT" clips.0.md5 | grep -cE '^[0-9a-f]{32}$')" "1"
check "receipts command lists both" "$(mc receipts | head -1 | cut -d' ' -f1)" "2"

echo "truncated pull during offload keeps the phone copy"
: > "$FAKE_ADB_LOG"
out=$(FAKE_ADB_TRUNCATE_PULL="new1" mc offload "$D/dest" --mode offload 2>&1)
check "short copy fails" "$(echo "$out" | grep -o 'copied [0-9]*, skipped [0-9]*, failed [0-9]*')" "copied 1, skipped 0, failed 1"
check "short copy: no md5, no rm" "$(count "md5sum '$R/new1")/$(count "rm -f '$R/new1")" "0/0"
check "short copy kept on phone" "$([ -f "$SRC/new1.mcraw" ] && echo kept)" "kept"
check "md5 fixed: take 2 now offloaded" "$([ -f "$SRC/Sub Folder/take 2.mcraw" ] && echo present || echo gone)" "gone"

echo "new since, against the offload receipt"
check "the failed, older clip is not new" "$(mc phone new | head -1)" "0 new clips since $(date '+%-d %b')"
sleep 1
printf '%.0s8' {1..12} > "$SRC/new3.mcraw"
check "a clip shot afterwards is" "$(mc phone new | head -1)" "1 new clip since $(date '+%-d %b')"

echo "clean run empties the phone"
out=$(mc offload "$D/dest" --mode offload 2>&1)
check "both copied and removed" "$(echo "$out" | grep -o 'copied [0-9]*, skipped [0-9]*, failed [0-9]*')" "copied 2, skipped 0, failed 0"
check "phone source empty" "$(clips_on_phone)" "0"
check "every file is on disk" "$(find "$D/dest" -name '*.mcraw' | wc -l | tr -d ' ')" "7"

echo "two MotionCam folders: DCIM (DirectLog) and Documents (MCRAW), listed and copied together"
# The owner's phone: a current build writes DirectLog movies to DCIM/MotionCam while MCRAW containers sit in
# Documents/MotionCam. Discovery used to keep the first folder and hide the second.
DC="$FAKE_ADB_ROOT/sdcard/DCIM/MotionCam"
RD=/sdcard/DCIM/MotionCam
mkdir -p "$DC/Trip"
printf '%.0s1' {1..30} > "$DC/261205_101512_VIDEO_23mm_LogC3_ARRI-WG3.mov"
printf '%.0s2' {1..31} > "$DC/Trip/261203_090000_VIDEO_23mm_LogC3_ARRI-WG3.mov"
printf '%.0s3' {1..9}  > "$DC/261205_101900.dng"
printf '%.0s4' {1..40} > "$SRC/261205_102010_VIDEO_23mm.mcraw"
printf '%.0s5' {1..41} > "$SRC/Sub Folder/261204_180501_VIDEO_117mm.mcraw"
out=$(mc phone sources)
check "both folders, DCIM first" "$(echo "$out" | cut -f1,2 | head -2 | tr '\t\n' ' |')" "DCIM 2|DOCUMENTS 2|"
check "sources total" "$(echo "$out" | tail -1)" "2 source(s), 4 clip(s)"
: > "$FAKE_ADB_LOG"
out=$(mc offload "$D/dest-both" --mode copy 2>&1)
check "listed from both" "$(echo "$out" | grep -o '[0-9]* file(s), .*' | head -1)" "4 file(s), 142 bytes from $RD + $R"
check "4 copied" "$(echo "$out" | grep -o 'copied [0-9]*, skipped [0-9]*, failed [0-9]*')" "copied 4, skipped 0, failed 0"
check "the still was not a recording" "$(count "pull $RD/261205_101900.dng")" "0"
check "DCIM movie filed by day" "$([ -f "$D/dest-both/20261205/261205_101512_VIDEO_23mm_LogC3_ARRI-WG3.mov" ] && echo yes)" "yes"
check "Documents clip filed into the same day" "$([ -f "$D/dest-both/20261205/261205_102010_VIDEO_23mm.mcraw" ] && echo yes)" "yes"
check "subfolder clips filed by their own day" "$(ls "$D/dest-both/20261203" "$D/dest-both/20261204" | grep -c 'VIDEO')" "2"
check "no root folder recreated" "$(ls "$D/dest-both" | grep -cE '^(DCIM|Documents|sdcard)$')" "0"
BOTH_RECEIPT=$(newest_receipt)
check "receipt source is the folder above both" "$(rjson "$BOTH_RECEIPT" source)" "/sdcard"
check "receipt lists both roots" "$(rjson "$BOTH_RECEIPT" sources.0)|$(rjson "$BOTH_RECEIPT" sources.1)" "$RD|$R"
check "every clip names its root" "$(grep -c '"sourceRoot" : ".*DCIM.*MotionCam"' "$BOTH_RECEIPT")/$(grep -c '"sourceRoot" : ".*Documents.*MotionCam"' "$BOTH_RECEIPT")" "2/2"
check "Copy left both folders untouched" "$(find "$DC" "$SRC" -name '*VIDEO*' | wc -l | tr -d ' ')" "4"
rm -rf "$FAKE_ADB_ROOT/sdcard/DCIM"
check "DCIM gone: Documents still listed" "$(mc phone sources | tail -1)" "1 source(s), 2 clip(s)"

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
