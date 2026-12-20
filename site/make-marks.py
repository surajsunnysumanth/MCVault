#!/usr/bin/env python3
"""Draws the site's dot-matrix marks with the app's own lettering (DotFont in DotMatrix.swift).
   Run from site/:  python3 make-marks.py   Writes assets/images/wordmark.svg, brand.svg and mark.svg."""
import re, pathlib
here = pathlib.Path(__file__).parent
swift = (here / "../Sources/MCVaultApp/DotMatrix.swift").read_text()
table = re.search(r'wide: .*?"""(.*?)"""', swift, re.S)[1].replace("\\\n", " ")
font = {e[0]: [int(e[i:i + 2], 16) for i in range(2, 12, 2)] for e in table.split() if len(e) == 12}

def lamps(text, x, y, gap=1):
    for ch in text:
        for i, bits in enumerate(font[ch]):
            for row in range(7):
                if bits >> row & 1: yield x + i, y + row
        x += 5 + gap

def svg(name, cols, rows, dots, radius=0, off="#202223", extra="", r=.4, pad=0):
    body = "".join(f'<circle cx="{x + .5:g}" cy="{y + .5:g}" r="{r}"/>' for x, y in dots)
    bg = f'<rect x="{-pad}" y="{-pad}" width="{cols + 2 * pad}" height="{rows + 2 * pad}" rx="{radius}" fill="#0b0c0d"/>'
    grid = f'<pattern id="o" width="1" height="1" patternUnits="userSpaceOnUse"><circle cx=".5" cy=".5" r=".3" fill="{off}"/></pattern>'
    (here / "assets/images" / name).write_text(
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{-pad} {-pad} {cols + 2 * pad} {rows + 2 * pad}">{grid}{bg}'
        f'<rect width="{cols}" height="{rows}" fill="url(#o)"/><g fill="#f6f7f4">{body}</g>{extra}</svg>\n')

word = "MCVAULT"; wide = len(word) * 6 - 1
svg("wordmark.svg", wide + 8, 13, lamps(word, 4, 3))
svg("brand.svg", wide + 4, 11, lamps(word, 2, 2), radius=1.6, pad=.5)
svg("mark.svg", 11, 11, lamps("M", 3, 2), radius=2.6, pad=1, r=.46,
    extra='<circle cx="9.5" cy="8.5" r=".75" fill="#ff6a2b"/>')
