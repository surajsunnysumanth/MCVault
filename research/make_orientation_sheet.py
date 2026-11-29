#!/usr/bin/env python3
"""Orientation contact sheet: one representative clip per device group, four rotations each,
laid out in HTML so the labels are exact, then screenshotted."""
import base64
import os
import shutil
import sqlite3
import subprocess

DB = os.path.expanduser("~/.mcvault/prototype.db")
WORK = "/tmp/osheet"
OUT_HTML = "/Users/suraj/Developer/MCVault/docs/orientation-sheet.html"
OUT_PNG = "/Users/suraj/Developer/MCVault/docs/orientation-sheet.png"
CURVE = "curves=all='0/0 0.04/0.19 0.15/0.42 0.4/0.68 0.75/0.90 1/1'"
ROT = {0: "", 90: "transpose=1,", 180: "hflip,vflip,", 270: "transpose=2,"}


def q(sql):
    con = sqlite3.connect(DB)
    rows = con.execute(sql).fetchall()
    con.close()
    return rows


rows, seen = [], set()
for cid, dev, rot, lens, path in q(
        "SELECT id, device_model, COALESCE(orientation,0), ROUND(lens_mm), path "
        "FROM clips WHERE num_frames>50 ORDER BY id"):
    if (dev, rot) in seen:
        continue
    seen.add((dev, rot))
    rows.append((cid, dev, rot, lens, path))

# A second S25U lens, to test whether the lens changes anything.
extra = q("SELECT id, device_model, COALESCE(orientation,0), ROUND(lens_mm), path FROM clips "
          "WHERE device_model LIKE 'sm-s938b%' AND num_frames>50 AND ROUND(lens_mm)=23 LIMIT 1")
if extra:
    rows.append(extra[0])

shutil.rmtree(WORK, ignore_errors=True)
os.makedirs(WORK, exist_ok=True)

cards = []
for idx, (cid, dev, rot, lens, path) in enumerate(rows, start=1):
    fdir = os.path.join(WORK, f"f{idx}")
    os.makedirs(fdir, exist_ok=True)
    subprocess.run(["/tmp/dumpframes", path, os.path.join(fdir, "f"), "1"],
                   capture_output=True)
    ppm = os.path.join(fdir, "f_00.ppm")
    if not os.path.exists(ppm):
        print("no frame:", path)
        continue

    imgs = {}
    for r in (0, 90, 180, 270):
        out = os.path.join(WORK, f"{idx}_{r}.jpg")
        vf = (f"{CURVE},eq=saturation=1.05,{ROT[r]}"
              f"scale=318:178:force_original_aspect_ratio=decrease,"
              f"pad=318:178:(ow-iw)/2:(oh-ih)/2:color=0x0a0b0c")
        subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", ppm, "-vf", vf,
                        "-q:v", "3", out], capture_output=True)
        imgs[r] = base64.b64encode(open(out, "rb").read()).decode()
    cards.append({"dev": dev, "lens": lens, "rot": rot, "imgs": imgs})
    print(f"row {idx}: {dev[:32]}  {lens}mm  sensor={rot}")

cells = []
for i, c in enumerate(cards, start=1):
    strip = "".join(
        f'<figure><img src="data:image/jpeg;base64,{c["imgs"][r]}"><figcaption>{r}°</figcaption></figure>'
        for r in (0, 90, 180, 270))
    cells.append(f'<div class="row"><div class="meta"><b>{i}. {c["dev"]}</b>'
                 f'<span>{int(c["lens"]) if c["lens"] else "?"} mm · sensor {c["rot"]}</span></div>'
                 f'<div class="strip">{strip}</div></div>')

html = f"""<!DOCTYPE html><html><head><meta charset="utf-8"><style>
:root {{ color-scheme: dark }}
body {{ margin:0; background:#0a0b0c; color:#eceae5;
        font:14px -apple-system, "SF Pro Text", Helvetica, Arial, sans-serif; }}
.wrap {{ padding:22px 24px 26px; width:1660px }}
h1 {{ font-size:17px; font-weight:600; margin:0 0 4px }}
p.lede {{ margin:0 0 18px; color:#8a8f94; font-size:13px }}
.row {{ display:flex; align-items:center; gap:14px; padding:9px 0;
        border-top:1px solid #1e2225 }}
.row:first-of-type {{ border-top:none }}
.meta {{ width:290px; flex:none }}
.meta b {{ display:block; font-size:13px; font-weight:600; color:#eceae5;
           white-space:nowrap; overflow:hidden; text-overflow:ellipsis }}
.meta span {{ font:11px ui-monospace, "SF Mono", monospace; color:#7f858a }}
.strip {{ display:flex; gap:10px }}
figure {{ margin:0 }}
img {{ display:block; border:1px solid #262b2e; border-radius:4px }}
figcaption {{ font:11px ui-monospace, "SF Mono", monospace; color:#8a8f94;
              text-align:center; padding-top:4px }}
.legend {{ margin-top:16px; color:#5f656a; font-size:12px }}
</style></head><body><div class="wrap">
<h1>MCVault — orientation check</h1>
<p class="lede">One clip per device (plus a second S25U lens). Each row shows the same frame at four
applied rotations. Tell me the column where the horizon is level for each row.</p>
{''.join(cells)}
<p class="legend">Rotations are applied clockwise from the raw decoder output. “sensor” is the container's
sensorOrientation field, shown to compare against what actually looks right.</p>
</div></body></html>"""

open(OUT_HTML, "w").write(html)
print("wrote", OUT_HTML, len(html) // 1024, "KB")
