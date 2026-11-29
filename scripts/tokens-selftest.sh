#!/bin/bash
# Tokens self-test: every custom property in design/TOKENS.css, both appearances, has a constant of the
# same value in Sources/MCVaultApp/Theme.swift. Colours compare as the (light, dark) pair passed to
# `dynamic(light:dark:)`; scalars compare as numbers (px, s and em stripped). Names map by dropping the
# group prefix (`--type-body` → `body`, `--Layout-navHeight` → `navHeight`, `--tracking-display` →
# `trackingDisplay`). The three tokens with no value slot in SwiftUI (`--font-system`, `--font-mono`,
# `--motion-spring`) are functions in Theme.swift and are skipped.
# Run: ./scripts/tokens-selftest.sh
set -u
cd "$(dirname "$0")/.." || exit 1
exec python3 -I - design/TOKENS.css Sources/MCVaultApp/Theme.swift <<'EOF'
import re, sys
css, swift = open(sys.argv[1]).read(), open(sys.argv[2]).read()
blocks = {a: dict(re.findall(r'--([\w-]+):\s*([^;]+);', b))
          for a, b in re.findall(r'\[data-appearance="(\w+)"\]\s*\{(.*?)\}', css, re.S)}
dark, light = blocks["dark"], blocks["light"]
colours = {n: (l.lower(), d.lower()) for n, l, d in
           re.findall(r'static let (\w+) = dynamic\(light: "([^"]+)", dark: "([^"]+)"\)', swift)}
scalars = dict(re.findall(r'static let (\w+): (?:CGFloat|Double) = ([-\d.]+)', swift))
skip = {"font-system", "font-mono", "motion-spring"}

def swift_name(token):
    t = re.sub(r'^(Layout|Typography|Field|Space)-', '', token)
    t = re.sub(r'^(radius|type|space|motion)-', '', t)
    t = re.sub(r'^tracking-(\w+)', lambda m: 'tracking' + m.group(1).capitalize(), t)
    return re.sub(r'-(\w)', lambda m: m.group(1).upper(), t)

failures = []
if set(dark) != set(light):
    failures.append(f"appearances differ in names: {sorted(set(dark) ^ set(light))}")
for token in dark:
    if token in skip:
        continue
    name, d, l = swift_name(token), dark[token].strip().lower(), light.get(token, "").strip().lower()
    if d.startswith("#"):
        if colours.get(name) != (l, d):
            failures.append(f"--{token}: css (light {l}, dark {d}), Theme.{name} {colours.get(name)}")
    else:
        if d != l:
            failures.append(f"--{token}: scalar differs by appearance ({l} / {d}); Theme has one value")
        if name not in scalars or abs(float(scalars[name]) - float(re.sub(r'(px|s|em)$', '', d))) > 1e-9:
            failures.append(f"--{token}: css {d}, Theme.{name} {scalars.get(name)}")
for f in failures:
    print("FAIL", f)
print(f"{len(dark)} tokens per appearance, {len(dark) - len(skip)} checked, {len(failures)} failures")
sys.exit(1 if failures else 0)
EOF
