# MCVault site

The marketing page for MCVault, served from GitHub Pages at
<https://mcvault.nocturnalsun.co/>.

Framework-free on purpose: one CSS file, one small JS file (the coloured lines), and the working demos in their
own folder. Relative URLs only, no external requests, no analytics. Dark only, like the app. Everything a visitor's browser fetches is in this folder.

## Layout

| path | what it is |
| --- | --- |
| `CNAME` | the custom domain; GitHub Pages drops the domain if a publish leaves this out |
| `index.html` | the whole page: hero, formats, library, grading, looks, phone, culling, Resolve, safety, drives, limits, download |
| `404.html` | GitHub Pages' not-found page |
| `assets/site.css` | the design tokens and every rule; tokens mirror `HW` in `Sources/MCVaultApp/Hardware.swift` |
| `assets/site.js` | draws the line from the MCVault screen to each `data-line` section; nothing else |
| `assets/demo/` | the working demos that stand in the figures: see below |
| `assets/fonts/` | Michroma (titles), Geist (text), Geist Mono (figures), self-hosted, with their OFL licences |
| `make-marks.py` | draws the dot-matrix `wordmark.svg` and `brand.svg` from the app's own `DotFont` |
| `assets/images/*.webp` | app screenshots, shown until a demo starts, or instead of it without JavaScript or WebGL 2 |
| `assets/images/social.jpg` | the 1200×630 link-preview card |

## The working demos

Each `<div class="demo" data-demo="grid|list|cal|develop|looks|phone|cull">` becomes a small working MCVault, opened
in that state, when it comes within 500 px of the screen. The screenshot inside it is the placeholder and the fallback.

- `clips.js`: the demo library. Real clips with made-up drives and dates; every count on screen is computed from it.
- `demo.js`, `demo.css`: the library, inspector, large viewer, phone page and sheets. Above 1180 px it lays out at
  1600×1000 and scales to the figure; from 760 px, 1200×900; below that, a stacked layout at full size.
- `pic.js`: the picture. The movies are **Apple Log**, developed in WebGL with formulas ported from `Grade.swift`,
  `LocalTone.swift` and `StandardLook`. If the app's grading changes, change this too. White balance is an
  approximation: the app re-develops the raw, and a browser cannot.
- `N.mp4` (640×480) and `N.webp` (graded first frame) per clip, plus one larger movie for the Develop figure.

Keys (X, P, U, 0 to 5, arrows, space) act only while focus is inside a demo. Nothing is saved or sent.
Use only footage the owner has cleared: no recognisable people, no venue names, no real drive names.

## Where the pictures come from

A **demo library**, not the owner's archive: one shooting day on three drives plus a phone. It is built in a
scratch data root from folders the owner cleared, with display aliases for the drive names — the recipe is in
the `mcvault-app-development` skill (`references/public-release.md`), including the SQL that seeds ratings and
picks so the inspector and the sidebar `Picks` count are not empty.

Captures are taken at **1600×1000 points, 2× pixel density**: `--size 1600x1000 --scale 2` writes a
3200×2000 PNG of the real 1600 pt layout. `--size 3200x2000` is *not* the same thing — it lays the app out
at 3200 points, keeps its 11 pt type at 11 px, and the result is unreadable once the image fits on a page.

The images ship at that 3200 px and the figures display at up to 1600 CSS px, so on a Retina screen the image
is 1:1 with the app's own type size. Below ~1630 px viewport it scales down with the layout; do not otherwise
resize it. Encode with `cwebp -q 74` (q 78–80 for the lighter views).

**Capture with the bundled app, never the bare binary.** `AppMark` reads `Contents/Resources/AppIcon.icns`
from beside the executable, so `.build/release/MCVaultApp` has no icon and every screenshot loses the mark in
the sidebar header. Build first (`./scripts/bundle-app.sh --no-install`) and run the binary inside
`build/MCVault.app`:

```sh
MCVAULT_HOME=~/scratch/demo-home ~/Developer/MCVault/build/MCVault.app/Contents/MacOS/MCVault \
  --snapshot hero.png --view grid --appearance dark --size 1600x1000 --scale 2 \
  --alias VAULT=Vault --alias "Macintosh HD=Local" --volume VAULT \
  --folder "/Volumes/VAULT/Raw Footage/20260101" --phone "Samsung S25" --select 1 --tile 230
cwebp -q 74 hero.png -o assets/images/hero.webp
```

A `<link rel="preload">`, or a `srcset` pair, made the browser fetch the wrong variant and cost ~2 s of LCP:
these images carry one `src` and no `srcset` for that reason.

When the app's chrome changes, every image here is stale at once. Re-shoot them all in one pass, update each
`<img>`'s `srcset`, `width`, `height` and alt text in the same edit, then re-run the checks below.

## Checks

```sh
python3 -m http.server -d site 8781 --bind 127.0.0.1        # then open http://127.0.0.1:8781/
CHROME_PATH="$HOME/.hermes/tools/chromium-1208/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing" \
  npx --yes lighthouse@12 http://127.0.0.1:8781/ --quiet --chrome-flags="--headless=new --no-sandbox" \
  --only-categories=performance,accessibility,best-practices,seo --output=json --output-path=/tmp/lh.json
```

Expect 98–100 / 100 / 100 / 100. Cache and compression insights are artefacts of `http.server` (it sends no
headers) and clear on Pages.

Two things worth checking by hand, because they bit before: a `<link rel="preload">` for the hero image that
carries a `srcset` makes the browser fetch the wrong variant twice and cost ~2 s of LCP — the
`fetchpriority="high"` on the `<img>` is enough; and the footer headings must be `h3`, not `h4`, or the
heading order fails (h2 → h4 is a jump).

## Publishing

The site lives in the app repository and is published from a `gh-pages` branch, not from `main`:

```sh
git subtree split --prefix=site -b gh-pages    # creates the branch from site/'s history
git push origin gh-pages
```

`git subtree split --prefix site HEAD:refs/heads/gh-pages` — the compound ref form — is **not** valid and
fails with `'HEAD:refs/heads/gh-pages' does not refer to a commit`, which then makes the push fail with
`src refspec gh-pages does not match any`. Use `-b <branch>`.

Then, if Pages is not configured yet:
`gh api -X POST repos/surajsunnysumanth/MCVault/pages -f 'source[branch]=gh-pages' -f 'source[path]=/'`

Verify the deployed pages rather than the root, and compare image **bytes** with the local files — a stale
copy of the same name answers 200 for ten minutes after a deploy.
