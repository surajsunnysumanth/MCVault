#!/usr/bin/env python3
"""Generate poster frames for every indexed clip, applying the confirmed orientation rule.

Writes ~/.mcvault/thumbs/<clipId>.jpg and stores the applied rotation back into the catalogue,
so the app and any future in-process renderer agree on what was done.

  python3 research/make_posters.py [--limit N] [--workers 6] [--force]
"""
import argparse
import json
import os
import sqlite3
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
RULES = os.path.join(HERE, "orientation-rules.json")
DB = os.path.expanduser("~/.mcvault/prototype.db")
THUMBS = os.path.expanduser("~/.mcvault/thumbs")
DUMP = "/tmp/dumpframes"
CURVE = "curves=all='0/0 0.04/0.19 0.15/0.42 0.4/0.68 0.75/0.90 1/1'"
ROT = {0: "", 90: "transpose=1,", 180: "hflip,vflip,", 270: "transpose=2,"}


def rotation_for(device: str, frame_or: int, rules) -> int:
    """Longest device-substring match wins; a rule that names a frame_orientation only applies to it."""
    dev = (device or "").lower()
    best, best_len = None, -1
    for r in rules:
        m = (r.get("match") or "").lower()
        if "frame_orientation" in r and r["frame_orientation"] != frame_or:
            continue
        if m == "" or m in dev:
            score = len(m) + (10 if "frame_orientation" in r else 0)
            if score > best_len:
                best, best_len = int(r["rotation"]), score
    return 0 if best is None else best


def poster(row, force):
    cid, path, device, num_frames, override, frame_or = row
    out = os.path.join(THUMBS, f"{cid}.jpg")
    if not force and os.path.exists(out) and os.path.getsize(out) > 2000:
        return cid, None, "cached"

    work = f"/tmp/poster_{cid}"
    os.makedirs(work, exist_ok=True)
    subprocess.run([DUMP, path, os.path.join(work, "f"), "1"], capture_output=True)
    ppm = os.path.join(work, "f_0000.ppm")
    if not os.path.exists(ppm):
        return cid, None, "no frame"

    # Per-clip override wins: orientation is decided at capture time (rotation lock, how the
    # phone was held), so the device rule is only a prior.
    rot = int(override) if override is not None else rotation_for(device, frame_or, RULES_CACHE)
    vf = f"{CURVE},eq=saturation=1.06,{ROT[rot]}scale=720:-2"
    r = subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", ppm, "-vf", vf,
                        "-q:v", "4", out], capture_output=True)
    for f in os.listdir(work):
        os.remove(os.path.join(work, f))
    os.rmdir(work)
    if r.returncode != 0:
        return cid, None, r.stderr.decode()[:80]
    return cid, rot, "ok"


RULES_CACHE = []


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--limit", type=int, default=0)
    ap.add_argument("--workers", type=int, default=6)
    ap.add_argument("--force", action="store_true")
    ap.add_argument("--only", type=int, default=0, help="re-render a single clip id")
    args = ap.parse_args()

    global RULES_CACHE
    RULES_CACHE = json.load(open(RULES))["rules"]
    os.makedirs(THUMBS, exist_ok=True)

    con = sqlite3.connect(DB)
    where = "num_frames > 0 AND present = 1"
    if args.only:
        where += f" AND id = {args.only}"
    limit = f" LIMIT {args.limit}" if args.limit else ""
    rows = con.execute(
        f"SELECT id, path, COALESCE(device_model,''), num_frames, rotation_override, "
        f"COALESCE(frame_orientation, -1) FROM clips "
        f"WHERE {where} ORDER BY id{limit}").fetchall()
    print(f"{len(rows)} clips, {args.workers} workers")

    done = {"ok": 0, "cached": 0}
    failures = []
    with ThreadPoolExecutor(max_workers=args.workers) as ex:
        for cid, rot, status in ex.map(lambda r: poster(r, args.force), rows):
            if status in done:
                done[status] += 1
            else:
                failures.append((cid, status))
            if rot is not None:
                con.execute("UPDATE clips SET rotation = ? WHERE id = ?", (rot, cid))
            if (done["ok"] + done["cached"] + len(failures)) % 50 == 0:
                print(f"  … {done['ok'] + done['cached'] + len(failures)}/{len(rows)}")
    con.commit()
    con.close()

    print(f"\nwrote {done['ok']} posters, {done['cached']} already present, {len(failures)} failed")
    for cid, why in failures[:10]:
        print("  !", cid, why)
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
