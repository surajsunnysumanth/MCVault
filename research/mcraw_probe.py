#!/usr/bin/env python3
"""Header-only MCRAW parser: extracts container metadata + frame index without decoding pixels.

Container layout (CONTAINER_VERSION 3):
  Header { char ident[7]="MOTION "; uint8 version }              # 8 bytes
  Item   { uint32 type; uint32 size }                            # type 3 = METADATA
  <json bytes>
  ... frame blocks ...
  [AudioIndex / GyroIndex / AccelIndex / OIS ...]
  Item{type=0 BUFFER_INDEX} + BufferIndex{int32 magic; int32 numOffsets; int64 indexDataOffset}
  <BufferOffset[] { int64 offset; int64 timestamp }>
"""
import json
import os
import struct
import sys

ITEM = struct.Struct("<II")
HEADER = struct.Struct("<7sB")
BUFFER_INDEX = struct.Struct("<iiq")
OFFSET = struct.Struct("<qq")
MAGIC = 0x8A905612


def read_item(f):
    b = f.read(8)
    if len(b) < 8:
        return None
    return ITEM.unpack(b)


def parse(path, max_frame_meta=3):
    out = {"path": path, "size": os.path.getsize(path)}
    with open(path, "rb") as f:
        ident, version = HEADER.unpack(f.read(8))
        out["ident"] = ident.decode("ascii", "replace").strip()
        out["container_version"] = version

        typ, size = read_item(f)
        if typ != 3:
            raise ValueError(f"expected METADATA(3) item, got {typ}")
        meta = json.loads(f.read(size))
        out["metadata"] = meta

        # EOF index
        f.seek(-(BUFFER_INDEX.size + 8), os.SEEK_END)
        typ, size = read_item(f)
        out["index_item_type"] = typ
        magic, num_offsets, index_data_offset = BUFFER_INDEX.unpack(f.read(BUFFER_INDEX.size))
        out["index_magic_ok"] = magic == MAGIC
        out["num_frames"] = num_offsets

        f.seek(index_data_offset)
        offsets = [OFFSET.unpack(f.read(16)) for _ in range(num_offsets)]
        ts = sorted(o[1] for o in offsets)
        if ts:
            out["first_ts_ns"] = ts[0]
            out["last_ts_ns"] = ts[-1]
            out["duration_s"] = round((ts[-1] - ts[0]) / 1e9, 3)
            if len(ts) > 1:
                deltas = [b - a for a, b in zip(ts, ts[1:])]
                med = sorted(deltas)[len(deltas) // 2]
                out["median_frame_interval_ms"] = round(med / 1e6, 3)
                out["median_fps"] = round(1e9 / med, 3) if med else None
                out["min_interval_ms"] = round(min(deltas) / 1e6, 3)
                out["max_interval_ms"] = round(max(deltas) / 1e6, 3)

        # first N frame metadata blocks
        frames = []
        for off, ts_ns in sorted(offsets, key=lambda o: o[1])[:max_frame_meta]:
            f.seek(off)
            t2, s2 = read_item(f)
            if t2 != 2:  # BUFFER
                continue
            f.seek(s2, os.SEEK_CUR)
            t3, s3 = read_item(f)
            if t3 != 3:
                continue
            frames.append({"timestamp_ns": ts_ns, "meta": json.loads(f.read(s3))})
        out["sample_frames"] = frames
    return out


if __name__ == "__main__":
    for p in sys.argv[1:]:
        r = parse(p)
        print(f"\n{'='*70}\n{r['path']}  ({r['size']/1e9:.2f} GB)")
        m = r["metadata"]
        print(f"container v{r['container_version']}, {r['num_frames']} frames, "
              f"{r.get('duration_s')}s @ {r.get('median_fps')} fps")
        print("\n-- CONTAINER METADATA (top-level keys) --")
        for k, v in m.items():
            s = json.dumps(v)
            print(f"  {k}: {s[:160]}{'...' if len(s) > 160 else ''}")
        if r["sample_frames"]:
            print("\n-- FRAME METADATA (frame 0) --")
            print(json.dumps(r["sample_frames"][0]["meta"], indent=2)[:3000])
