# MCVault site

The marketing page for MCVault, served from GitHub Pages at
<https://surajsunnysumanth.github.io/MCVault/>.

Framework-free on purpose: one CSS file, one small JS file (the appearance toggle), relative URLs only, no
external requests, no analytics, no webfonts. Everything a visitor's browser fetches is in this folder.

## Layout

| path | what it is |
| --- | --- |
| `index.html` | the whole page: hero, formats, library, culling, drives, edit, limits, download |
| `404.html` | GitHub Pages' not-found page |
| `assets/site.css` | the design tokens and every rule — tokens mirror `Sources/MCVaultApp/Theme.swift` |
| `assets/site.js` | remembers light/dark; nothing else |
| `assets/images/*.webp` | screenshots, 2240 px wide with a 1120 px pair for `srcset` |
| `assets/images/social.jpg` | the 1200×630 link-preview card |

## Where the pictures come from

A **demo library**, not the owner's archive: one shooting day on three drives plus a phone. It is built in a
scratch data root from folders the owner cleared, with display aliases for the drive names — the recipe is in
the `mcvault-app-development` skill (`references/public-release.md`), including the SQL that seeds ratings and
picks so the inspector and the sidebar `Picks` count are not empty.

Captures are taken at 3200×2000 with the snapshot harness (`--size 3200x2000`), resized to 2240 px, and
encoded with `cwebp -q 80` (q 74 for the densest grids). Do not downscale a capture below 2240: it ships at
2× on a 1120 px container, and a 1× image is visibly soft on any Mac that has a Retina display.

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
