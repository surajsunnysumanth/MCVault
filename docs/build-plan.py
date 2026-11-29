#!/usr/bin/env python3
"""Inline the mockup stills into a single self-contained HTML file."""
import base64
import pathlib
import sys

docs = pathlib.Path(__file__).parent
assets = docs / "mockup-assets"
template = (docs / "feature-plan.template.html").read_text()
out = docs / "feature-plan.html"

def data_uri(path: pathlib.Path) -> str:
    b = path.read_bytes()
    return "data:image/jpeg;base64," + base64.b64encode(b).decode()

subs = {}
for i in range(8):
    subs[f"{{{{P{i}}}}}"] = data_uri(assets / f"p{i}.jpg")
    subs[f"{{{{V{i}}}}}"] = data_uri(assets / f"v{i}.jpg")

# Build the strip from already-resolved data URIs, then substitute it last.
tiles = "\n                ".join(
    f'<img src="{subs[f"{{{{V{i}}}}}"]}" alt="frame {i + 1}">' for i in range(8)
)
subs["{{STRIPTILES}}"] = tiles

missing = []
for token, value in subs.items():
    if token not in template:
        missing.append(token)
    template = template.replace(token, value)

leftover = [t for t in ("{{P", "{{V", "{{STRIP") if t in template]
out.write_text(template)
size = out.stat().st_size
print(f"wrote {out}  {size/1024/1024:.2f} MB")
if missing:
    print("tokens not present in template:", missing)
if leftover:
    print("UNREPLACED TOKENS:", leftover)
    sys.exit(1)
