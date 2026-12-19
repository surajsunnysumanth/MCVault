#!/bin/bash
# Offload self-test: drives the real `mcindex offload` path against the scripted adb in scripts/fakeadb,
# so list / copy / resume / checksum / delete-after-verify are exercised without a phone on the desk.
#
# The parser has unit tests; this covers everything that touches the filesystem and adb. The phone
# browser, receipts and Copy-vs-Offload rules are covered by phone-browser-selftest.sh.
# Run: ./scripts/offload-selftest.sh
set -u
cd "$(dirname "$0")/.." || exit 1
CLI="$PWD/.build/release/mcindex"
[ -x "$CLI" ] || { echo "build first: swift build -c release"; exit 1; }

D=$(mktemp -d /tmp/mcvault-offload-XXXX)
trap 'rm -rf "$D"' EXIT
export MCVAULT_ADB="$PWD/scripts/fakeadb/adb"
# Never a real iPhone: no stand-in root, so none is attached.
export MCVAULT_IDEVICE_DIR="$PWD/scripts/fakeidevice"; unset FAKE_IPHONE_ROOT
export FAKE_ADB_ROOT="$D/phone"
export MCVAULT_RECEIPTS_DIR="$D/receipts"
SRC="$FAKE_ADB_ROOT/sdcard/Documents/MotionCam"
mc() { "$CLI" "$@" --db "$D/catalog.db"; }

mkdir -p "$SRC/Sub Folder" "$D/dest"
printf '%.0s7' {1..64} > "$SRC/a.mcraw"
printf '%.0s9' {1..32} > "$SRC/Sub Folder/take 2.mcraw"

pass=0; fail=0
check() { if [ "$2" = "$3" ]; then echo "  ok   $1"; pass=$((pass+1)); else echo "  FAIL $1: expected [$3], got [$2]"; fail=$((fail+1)); fi; }

echo "device discovery"
check "one device, usable" "$(mc devices | wc -l | tr -d ' ')" "1"

echo "scan"
check "two files found" "$(mc offload "$D/dest" --dry-run | grep -c '^  [0-9]')" "2"

echo "copy"
out=$(mc offload "$D/dest" --verify 2>&1)
check "both copied, none failed" "$(echo "$out" | grep -o 'copied [0-9]*, skipped [0-9]*, failed [0-9]*')" "copied 2, skipped 0, failed 0"
check "subfolder + space preserved" "$([ -f "$D/dest/Sub Folder/take 2.mcraw" ] && echo yes)" "yes"

echo "resume"
out=$(mc offload "$D/dest" 2>&1)
check "second run skips both" "$(echo "$out" | grep -o 'copied [0-9]*, skipped [0-9]*, failed [0-9]*')" "copied 0, skipped 2, failed 0"

echo "truncated copy is rejected and removed"
out=$(FAKE_ADB_TRUNCATE_PULL="take 2" mc offload "$D/dest2" 2>&1)
check "failure reported" "$(echo "$out" | grep -o 'failed [0-9]*')" "failed 1"
check "partial file deleted" "$([ -e "$D/dest2/Sub Folder/take 2.mcraw" ] && echo present || echo absent)" "absent"
check "no .part left behind" "$(find "$D/dest2" -name '*.mcvault-part' | wc -l | tr -d ' ')" "0"

echo "delete after verified copy"
rm -rf "$SRC"; mkdir -p "$SRC" "$D/dest3"
printf '%.0s5' {1..16} > "$SRC/one.mcraw"
out=$(mc offload "$D/dest3" --verify --delete 2>&1)
check "copied then removed from phone" "$(echo "$out" | grep -o 'removed [0-9]* file')" "removed 1 file"
check "phone copy gone" "$([ -f "$SRC/one.mcraw" ] && echo present || echo gone)" "gone"
check "local copy kept" "$([ -f "$D/dest3/one.mcraw" ] && echo kept)" "kept"

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
