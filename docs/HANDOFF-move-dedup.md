# MCVault handoff — move dedupe, 0.5.0 boundary

As of 11 December 2026.

## One-line state

MCVault is on `develop` with a verified fix for moving clips whose destination already has the clip:
identical destinations complete the move and remove the source; different files are skipped with the source
kept. The fix is installed locally as 0.5.0 (233) but is **not in the public v0.5.0 release**.

## Repositories and versions

| Item | State |
|---|---|
| Dev repo | `~/Developer/MCVault`, branch `develop`, HEAD `f777804` |
| Dev build | `build/MCVault.app`, **0.5.0 (233)**, ad-hoc signed |
| Installed app | `/Applications/MCVault.app`, **0.5.0 (233)**, installed from the dev build; not launched after install |
| Previous install | `/tmp/MCVault-0.5.0-45.app` |
| Public release clone | `~/Developer/mcvault-release`, `main` at `9d94deb`, pushed |
| Public tag | `v0.5.0` points at `1b4a566` (pre-move-fix source) |
| Public release assets | `MCVault-0.5.0.dmg`, `MCVault.sha256`, `mlvhelper-0.1.0-source.tar.gz`; exactly one DMG |
| Website | `gh-pages` built from `c249050`; live at https://surajsunnysumanth.github.io/MCVault/ |
| Release URL | https://github.com/surajsunnysumanth/MCVault/releases/tag/v0.5.0 |

The public release contains the blue Aperture build and the rich demo screenshots/site copy, but **not** the
move dedupe fix.

## The issue

Moving a clip to a folder that already contained a file with the same name reported only “already exists”
and skipped it. The source stayed behind, so the user could not complete the move or clear the source through
the app.

## The fix

Files:

- `Sources/MCRAWCore/ClipMover.swift`
- `Tests/MCRAWCoreTests/ClipMoverTests.swift`
- `scripts/move-selftest.sh` (date-folder-aware; 40 checks)
- Skill reference `~/.hermes/skills/software-development/mcvault-app-development/references/file-operations.md`

Commit: `f777804` — `Complete a move when the destination already has the clip`.

### Move behaviour

For a **move** where the destination path exists:

1. Plan returns `.keepDestination(target:)` rather than `.skip`.
2. `SafeFile.identical(source, target)` reads both files fully and compares digests. It also re-checks both
   file stamps after reading, so a file edited during verification is not accepted as a duplicate.
3. **Identical:** unlink the source, keep the existing destination untouched, append a journal entry with
   `kind: "dedupe"` and the source’s original `fromStamp`, then `catalog.relocate` the source row onto the
   destination. This folds any stale destination row and preserves ratings, labels, tags, notes and frames.
4. **Different bytes:** skip that clip and keep the source. Never overwrite the destination and never remove
   the source without a positive byte match.
5. **Copy:** unchanged — an existing destination is still just a skip; a copy never removes the source.
6. The batch refusal rules are unchanged: mounted DNG sequence, missing/cloud placeholder, or moving into the
   source folder still refuses the batch before anything moves.
7. Multiple selected clips that claim the same destination name are still guarded by the `claimed` set; only
   the first is considered for the dedupe, the rest are skipped.

### Undo

`undo-move` recognizes `kind: "dedupe"`:

- The destination must still exist and match the recorded destination stamp.
- The source path must be absent and its parent recreated if needed.
- Copy the destination back to the source with `SafeFile.copyVerified`.
- Restore the source’s original mtime from `fromStamp`, then relocate the source row back.
- **Do not delete the destination.** It predated the move and remains the user’s file.

`FileStamp`/`MoveJournal.Entry` gained an optional `fromStamp`; old journals without it still decode.

## Verification already done

- `swift test` — **371 XCTest, 4 skipped, 0 failures**, plus **9 Swift Testing**.
- `./scripts/move-selftest.sh` — **40 passed, 0 failed**. Covers:
  - identical destination → source removed, destination untouched, row adopted, journal `dedupe`
  - dedupe undo → source restored, destination still present
  - different bytes → skip, source kept
  - date-folder filing, cross-volume move, same-volume rename, annotations, undo, modified-file refusal
- Release build completed; app bundle signature verified.
- **Not verified interactively:** a real drag-and-drop move in the window. The model and CLI paths are proven;
  the user still needs to try the gesture in the installed build.

## Important boundary

Do **not** bump the version, rebuild a release, or publish the fix without explicit approval. The installed
local app is 0.5.0 (233); the public release is 0.5.0 with no dedupe fix and tag `1b4a566`.

If the user approves a release, the next agent will need to:

1. Sync the changed files (`ClipMover.swift`, tests, `move-selftest.sh`) into the release worktree.
2. Bump the version only with explicit approval.
3. Build from the release worktree, not the dev build.
4. Follow the current DMG rule: mounted volume `<App> <version>` plus `VERSION.txt`; upload exactly one
   versioned DMG (the stable `MCVault.dmg` was deliberately removed).
5. Update the site download link to the new versioned filename; the site currently points at
   `releases/latest/download/MCVault-0.5.0.dmg`.
6. Verify mounted version/build, `VERSION.txt`, signature, downloaded asset digest and live site bytes.

## Open follow-ups / risks

- **Verification latency:** duplicate checking reads both files fully. On very large clips there is no progress
  granularity while the digest pass runs; the UI may look idle. A future improvement could report verification
  progress or reuse a cheaper verified identity.
- **Report wording:** a successful dedupe is reported as “moved”; it is not visually distinguished from a
  normal move in the batch summary. The reason is visible only in the journal/history, not the outcome line.
- **Permanent source removal:** the duplicate path uses `unlink`, not Trash. It is gated by a full byte match,
  but this is a destructive operation.
- **No interactive check:** see above.
- **Public history:** user approved leaving old commit history alone. Write short, user-facing commit subjects
  going forward; do not rewrite published history without explicit instruction.

## Working tree notes

In `~/Developer/MCVault`:

- Branch `develop`
- Untracked `design/overhaul/` — leave it alone
- The move fix is committed at `f777804`

In `~/Developer/mcvault-release`:

- `main` at `9d94deb` (site/docs/release asset changes), pushed
- `gh-pages` at `c249050`
- Uncommitted `out/MCVault.dmg`, `out/MCVault.sha256`, untracked `out/MCVault-0.5.0.dmg` from the last local
  DMG assembly; the published asset is the versioned one. Do not confuse these with a new release.

## Useful commands

```bash
cd ~/Developer/MCVault
swift test
./scripts/move-selftest.sh
./scripts/bundle-app.sh --no-install
```

Never launch the app or steal focus; the owner uses a tiling window manager. Verify UI through files, catalogue
rows, or offscreen snapshots.

## Product/owner constraints

- Work on `develop`; `main`/public release only for an approved release.
- Never bump a version or publish without explicit approval.
- Never install or ship until the owner has seen and approved the result, except when they explicitly ask for
  installation.
- Keep public commit subjects clean; no harness flags, test counts, private paths or withdrawn-release stories.
- The web screenshots are a demo library built from the allowed `20260101` footage, not the owner’s real
  library.
- The current public release has exactly one DMG, versioned and labelled with `VERSION.txt`; keep it that way.
