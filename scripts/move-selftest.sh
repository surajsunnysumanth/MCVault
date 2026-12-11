#!/bin/bash
# Move self-test: drives the real `mcindex move` / `undo-move` against a scratch catalogue, with two temp
# directories standing in for two disks (--volume-roots makes each its own "volume", so the cross-volume
# copy → verify → publish → delete path runs for real). Nothing touches ~/.mcvault.
#
# Rows are inserted directly: the scanner needs real MotionCam containers, and the move never re-parses.
# Run: ./scripts/move-selftest.sh
set -u
cd "$(dirname "$0")/.." || exit 1
CLI="$PWD/.build/release/mcindex"
[ -x "$CLI" ] || { echo "build first: swift build -c release"; exit 1; }

D=$(mktemp -d /tmp/mcvault-move-XXXX)
trap 'rm -rf "$D"' EXIT
A="$D/volA/shoot day"; B="$D/volB/archive"; DB="$D/cat.db"; J="$D/moves.json"
DAY=$(date +%Y%m%d)
mkdir -p "$A" "$B"
ROOTS="$D/volA:$D/volB"
mc() { "$CLI" "$@" --db "$DB" --journal "$J" --volume-roots "$ROOTS"; }
q() { sqlite3 "$DB" "$1"; }

pass=0; fail=0
check() { if [ "$2" = "$3" ]; then echo "  ok   $1"; pass=$((pass+1)); else echo "  FAIL $1: expected [$3], got [$2]"; fail=$((fail+1)); fi; }

# Three clips: two tiny, one 20 MB so the copy crosses several 8 MB chunks.
printf 'mcraw-one'  > "$A/C1_one.mcraw"
printf 'mcraw-two!' > "$A/C2_two.mcraw"
dd if=/dev/urandom of="$A/C3_three.mcraw" bs=1m count=20 2>/dev/null
md5_of() { md5 -q "$1"; }
M1=$(md5_of "$A/C1_one.mcraw"); M2=$(md5_of "$A/C2_two.mcraw"); M3=$(md5_of "$A/C3_three.mcraw")

"$CLI" stats --db "$DB" >/dev/null   # creates the schema
for f in C1_one C2_two C3_three; do
  p="$A/$f.mcraw"
  q "INSERT INTO clips (path, fingerprint, volume, file_size, mtime, container_version, num_frames, indexed_at)
     VALUES ('$p', 'fp-$f', 'Macintosh HD', $(stat -f %z "$p"), $(stat -f %m "$p"), 1, 10, 0);"
done

echo "annotate"
mc rate 4 1 >/dev/null; mc flag pick 1 >/dev/null; mc tag add interview 1 >/dev/null
mc meta 1 --label red --note "keeper take" --rotation 90 >/dev/null
mc rate 2 2 >/dev/null; mc flag reject 2 >/dev/null; mc meta 2 --tags "b-roll,dusk" >/dev/null
mc meta 3 --rotation 270 --note "long one" >/dev/null
SNAP="SELECT id, rating, flag, label, tags, notes, rotation, rotation_override FROM clips ORDER BY id"
BEFORE=$(q "$SNAP")
check "annotations written" "$(q "SELECT COUNT(*) FROM clips WHERE rating>0 OR rotation_override IS NOT NULL")" "3"

echo "refusals touch nothing"
out=$(mc move "$A" 1 2 3 2>&1)
check "onto itself is refused" "$(echo "$out" | grep -c 'onto itself')" "3"
q "UPDATE clips SET present = 0 WHERE id = 3"
out=$(mc move "$B" 1 2 3 2>&1)
check "offline clip refuses the whole batch" "$(echo "$out" | tail -1)" "Move to archive: refused, nothing moved (1 unsafe)"
check "no file moved by a refused batch" "$(find "$A" -type f | wc -l | tr -d ' ')/$(find "$B" -type f | wc -l | tr -d ' ')" "3/0"
check "no journal from a refused batch" "$([ -f "$J" ] && echo yes || echo no)" "no"
q "UPDATE clips SET present = 1 WHERE id = 3"

echo "collision with different bytes is skipped, never clobbered"
mkdir -p "$B/$DAY"
printf 'someone else' > "$B/$DAY/C2_two.mcraw"
out=$(mc move "$B" 2 2>&1)
check "collision reported as skip" "$(echo "$out" | tail -1)" "Move to archive: moved 0, skipped 1, failed 0"
check "destination file untouched" "$(cat "$B/$DAY/C2_two.mcraw")" "someone else"
check "source untouched" "$(md5_of "$A/C2_two.mcraw")" "$M2"
rm "$B/$DAY/C2_two.mcraw"

echo "identical destination completes the move"
cp "$A/C2_two.mcraw" "$B/$DAY/C2_two.mcraw"
out=$(mc move "$B" 2 2>&1)
check "duplicate reported as moved" "$(echo "$out" | tail -1)" "Move to archive: moved 1, skipped 0, failed 0"
check "source removed" "$([ -f "$A/C2_two.mcraw" ] && echo yes || echo no)" "no"
check "destination untouched" "$(md5_of "$B/$DAY/C2_two.mcraw")" "$M2"
check "row adopted destination" "$(q "SELECT path FROM clips WHERE id = 2")" "$B/$DAY/C2_two.mcraw"
check "journal records a dedupe" "$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["entries"][0]["kind"])' "$J")" "dedupe"
out=$(mc undo-move 2>&1)
check "dedupe undo restores source" "$([ -f "$A/C2_two.mcraw" ] && echo yes || echo no)" "yes"
check "dedupe undo keeps destination" "$([ -f "$B/$DAY/C2_two.mcraw" ] && echo yes || echo no)" "yes"
check "dedupe undo points row at source" "$(q "SELECT path FROM clips WHERE id = 2")" "$A/C2_two.mcraw"
rm "$B/$DAY/C2_two.mcraw"

echo "cross-volume move"
src_inode=$(stat -f %i "$A/C3_three.mcraw")
out=$(mc move "$B" 1 2 3 2>&1)
echo "$out" | sed 's/^/    /'
check "summary" "$(echo "$out" | tail -1)" "Move to archive: moved 3, skipped 0, failed 0"
check "files at destination, bytes identical" \
  "$(md5_of "$B/$DAY/C1_one.mcraw")$(md5_of "$B/$DAY/C2_two.mcraw")$(md5_of "$B/$DAY/C3_three.mcraw")" "$M1$M2$M3"
check "sources gone" "$(find "$A" -type f | wc -l | tr -d ' ')" "0"
check "new inode (copied across, not renamed)" "$([ "$(stat -f %i "$B/$DAY/C3_three.mcraw")" != "$src_inode" ] && echo copied)" "copied"
check "no partial files left" "$(find "$B" -name '*mcvault-partial*' | wc -l | tr -d ' ')" "0"
check "one row per clip, ids unchanged" "$(q "SELECT group_concat(id) FROM clips ORDER BY id")" "1,2,3"
check "paths point at destination" "$(q "SELECT COUNT(*) FROM clips WHERE path LIKE '$B/%'")" "3"
check "no duplicate paths" "$(q "SELECT COUNT(DISTINCT path) FROM clips")" "3"
check "annotations intact" "$(q "$SNAP")" "$BEFORE"
check "size/mtime match the new file" \
  "$(q "SELECT file_size || ' ' || CAST(mtime AS INTEGER) FROM clips WHERE id = 3")" \
  "$(stat -f '%z %m' "$B/$DAY/C3_three.mcraw")"
check "journal written with 3 entries" \
  "$(python3 -I -c 'import json,sys; print(len(json.load(open(sys.argv[1]))["entries"]))' "$J")" "3"

echo "undo"
out=$(mc undo-move 2>&1)
check "summary" "$(echo "$out" | tail -1)" "Undo move: moved 3, skipped 0, failed 0"
check "files back, bytes identical" \
  "$(md5_of "$A/C1_one.mcraw")$(md5_of "$A/C2_two.mcraw")$(md5_of "$A/C3_three.mcraw")" "$M1$M2$M3"
check "destination files gone" "$(find "$B" -type f | wc -l | tr -d ' ')" "0"
check "rows back at the original paths" "$(q "SELECT COUNT(*) FROM clips WHERE path LIKE '$A/%'")" "3"
check "annotations still intact" "$(q "$SNAP")" "$BEFORE"
check "journal cleared" "$([ -f "$J" ] && echo yes || echo no)" "no"

echo "undo skips a file modified since the move"
mc move "$B" 1 2 3 >/dev/null 2>&1
printf 'edited' >> "$B/$DAY/C2_two.mcraw"
out=$(mc undo-move 2>&1)
check "summary" "$(echo "$out" | tail -1)" "Undo move: moved 2, skipped 1, failed 0"
check "reason given" "$(echo "$out" | grep -c 'C2_two.mcraw: modified since the move')" "1"
check "modified file left where it is" "$([ -f "$B/$DAY/C2_two.mcraw" ] && echo yes)" "yes"
check "its row still points at it" "$(q "SELECT path FROM clips WHERE id = 2")" "$B/$DAY/C2_two.mcraw"

echo "same-volume move is a rename"
mkdir -p "$D/volA/sorted"
inode=$(stat -f %i "$A/C3_three.mcraw")
out=$(mc move "$D/volA/sorted" 3 2>&1)
check "summary" "$(echo "$out" | tail -1)" "Move to sorted: moved 1, skipped 0, failed 0"
check "same inode (renamed, not copied)" "$(stat -f %i "$D/volA/sorted/$DAY/C3_three.mcraw")" "$inode"
check "annotations intact" "$(q "SELECT rotation_override || ' ' || notes FROM clips WHERE id = 3")" "270 long one"

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
