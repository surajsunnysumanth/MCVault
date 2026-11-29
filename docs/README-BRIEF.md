# Brief: write the public README for MCVault

You are writing the front page for a Mac app, for people who have never used RAW video before. The
audience is filmmakers, content creators and curious beginners who have heard of "shooting RAW on a
phone" but do not know the vocabulary. It will also be read by people who already know DaVinci Resolve
and MotionCam — they should not find it wrong, but they are not the ones it is written for.

## Rules that matter more than style

1. **No jargon without a plain explanation in the same sentence.** If you need a term like RAW, log,
   proxy or DNG, explain it in everyday words the first time. Never stack acronyms.
2. **Do not invent features, numbers or screenshots.** Only the capabilities listed below exist.
3. **Say what it does not do yet.** There is an honest-limits section; a README that oversells is the
   fastest way to lose a newcomer.
4. **No personal paths, client names, shoot names or machine names.** This is a public document.
5. **British spelling** (colour, organise, catalogue), the owner's preference. Sentence case headings.
6. Plain, warm, confident prose. No hype words ("revolutionary", "game-changing", "seamless"), no
   exclamation marks, no emoji in headings. Short paragraphs. Aim for 700–900 words.

## What the app is

MCVault is a Mac app that catalogues, reviews and organises video shot with **MotionCam**, the phone app
that records RAW video from the sensor instead of the phone's own processed video.

One sentence to build the opening around: *your phone shoots cinema-grade footage, and this is where you
sort it, judge it, and get it into your editor.*

## The two kinds of footage it understands (explain simply)

- **RAW video (`.mcraw`)**: every frame is the sensor's raw data, like a digital negative per frame. The
  biggest latitude for grading, the largest files, and the picture has to be developed before it looks
  normal.
- **DirectLog (`.mov`)**: MotionCam develops and encodes a flat "log" picture while you record. It is
  already an ordinary movie file — smaller, plays instantly, still keeps far more highlight and shadow
  detail than the phone's normal video. What it gives up is the ability to re-develop the image later.

Both live in the same library, and MCVault labels which is which.

## What it can do (the complete list — do not add to it)

- Browse a whole drive of footage in a list, a grid of thumbnails, or a calendar of shooting days.
- Automatically make a cover picture for every clip, so a folder of numbers becomes something you can
  actually look at.
- Rate clips, mark picks and rejects, add colour labels, tags and notes.
- Search and filter by camera, lens, frame rate, resolution, tag, rating, pick/reject, day, media type
  (RAW or DirectLog), and whether a proxy exists. Save a combination as a view.
- Play a clip in the app with sound and a scrubber. RAW clips play through a free decoder engine;
  DirectLog files play directly.
- Bake a **proxy** — a smaller stand-in file — in two flavours: "ready to post", with the app's own look
  baked in, or "matches the raw", made so you can swap between proxy and original inside Resolve without
  the picture jumping. Proxies can live beside the footage or in the app's folder.
- Mount a RAW clip as a DNG sequence that DaVinci Resolve reads, so you can grade the original frames.
- Export a single frame as a DNG still.
- Move clips into folders, with a rule that files each one into its shooting day automatically.
- Find duplicate recordings across drives.
- Offload clips from an Android phone over USB, filing them by date as they come off.
- Keep working when a drive is unplugged: clips stay listed and marked offline rather than vanishing.
- A command-line tool, `mcindex`, does the same cataloguing headlessly for scripts and big batches.

## Requirements (state plainly)

- A Mac with Apple silicon, macOS 14 or newer.
- MotionCam on an Android phone (or iPhone, for capture) to shoot the footage.
- For RAW playback and proxies, the free `mcraw4vulkan` engine must be installed. DirectLog files play
  without it.
- Today it is built from source (a shell script produces the app and installs it). There is no notarised
  installer yet — say that in the install section without apology, and give the two commands.

## Honest limits (keep this section short and specific)

- No signed/notarised installer yet; you build it yourself.
- macOS only. No Windows or Linux.
- Phone offload is Android.
- DirectLog plays as recorded: there is no colour-space conversion to display it "normally" yet.
- RAW clips need the separate decoder engine; without it they are catalogued and described but not
  playable.

## Required shape

1. Title and a one-line description.
2. A short opening paragraph: who it is for and the problem it solves.
3. "Two ways to shoot, one library" — the RAW vs DirectLog explainer.
4. "What you can do" — a tight list or short groups, not a feature dump.
5. "How it fits your edit" — three or four sentences on Resolve: proxies, DNG sequences, moving files.
6. "Getting started" — requirements and the two build commands, plus a note that it is source-only for now.
7. "What it does not do yet".
8. A closing line inviting feedback, and a place for licence/credits.

## Output

Write the complete markdown README to the path given in the task, and nothing else. Do not edit any other
file in the repository. When you finish, print one line: the word DONE followed by the path you wrote.
