# MCVault 0.6.0

Grade your MotionCam RAW clips in MCVault and export finished movies, review every kind of clip in one large
viewer, and choose where your exports are saved.

## Develop, for MotionCam RAW

- **Grade a clip in the expanded viewer**: white balance, exposure, contrast, highlights, shadows, whites,
  blacks, clarity, vibrance and saturation.
- **The Raw base rolls highlights off gently**, so what the camera recorded stays visible instead of cutting to
  white. Switch to Standard for the usual picture.
- **The recording is never changed.** A grade is kept in your library, can be reset at any time, and *Before*
  shows the clip without it.
- **Copy a grade and paste it** onto another clip or a whole selection. White balance is left alone unless you
  ask for it.
- **Graded clips are marked** in the grid and list, and their thumbnails show the grade.

## Export the result

- **Graded movies**, with sound: *Share* (HEVC 10-bit), *Edit* (ProRes 422 HQ) or *Archive* (ProRes 4444).
- **DNG stills carry the grade** as raw settings. The sensor data is untouched. Lightroom and Camera Raw read
  the tone and colour settings as their own sliders; other apps may read only white balance and exposure.
- **If a Look is on when you export a movie, it is included.** Proxies and Send to Resolve do not carry a grade
  or a Look.

## One large viewer for every clip

- **Expand works on every kind of clip**, not only RAW, and the arrow keys step through the library.
- **Review and Develop tabs**: pick, reject, rate, label, tag and write notes without leaving the picture.
- **Zoom to 100%** with `Z` or a double-click, then drag to look around.
- **Full or Half resolution** for RAW playback.

## Settings

- **Choose where DNG stills and graded movies go**: next to the clip, or a folder of your own. If that folder's
  drive is not connected, the file is saved next to the clip and MCVault says so.
- Export locations, proxies, the decoder and the cache are now in one Settings sheet (`⌘,`).
- **MCVault notices new versions while it is open**, not only when it starts. The sidebar shows *Update*
  beside Settings, and *Check for updates* covers both MCVault and the decoder.

## Also

- **Send to Resolve lays clips out in the order they were shot**, whatever order they were selected in.
- **Moving a clip to a folder that already has it now completes.** The two files are compared in full first; if
  they differ, both are kept.

## Installing

Download **MCVault-0.6.0.dmg**, open it, and drag MCVault into Applications. Replacing an older copy is all an
update needs: your library, ratings, flags and saved views carry across. The mounted disk image is labelled
**MCVault 0.6.0**, and its `VERSION.txt` records the build and release tag.

The first launch needs **right-click → Open** — MCVault is signed locally but not notarised — and after that
it opens normally. RAW playback, Develop and graded exports need the free `mcraw4vulkan` decoder, which Settings
installs for you. DirectLog `.mov` files play without it.

Requirements: Apple silicon, macOS 14 or later.
