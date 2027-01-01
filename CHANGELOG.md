# Changelog

## 0.9.0 — 2 January 2027

Film stocks, in and out points, trimming, live scrubbing, and a faster way to get RAW clips into Resolve.

- **Film**: with the Spektrafilm plug-in installed, Develop can put a clip on a film stock and print. Each clip uses
  Standard, Film or a LUT. What used to be called a look is now called a LUT. Needs Spektrafilm 0.6 or later.
- **One tile per recording**: a clip that is on more than one drive is shown once, from a drive that is connected. Its
  dots say where the other copies are, and choosing a drive shows that drive's own. Ratings, flags, labels, tags and
  notes go to every copy.
- **Reset Grade** in the right-click menu puts one clip or a whole selection back to as shot, with Undo.
- Thumbnails of clips without a grade show the Rec.709 picture that plays, not a flat or muted one. Existing ones are made
  again in the background.
- **Move and copy MotionCam's files too**: choose whether links and MCRAW MOVs go along with their clips.
- **Stills as pictures**: the Still key saves a JPG or PNG of what you see, film and LUT included, and the raw DNG with it.
  They go to a `Stills` folder beside the clip. You can choose another place in Settings.
- **In and out points**: `I` and `O` mark the part you want. Playback, exports and Resolve timelines follow it.
- **Trim RAW clips** to their in and out points, as a smaller `.mcraw` with every frame copied and checked.
- **Remove duplicates and links**: keep either the MCRAW or the MCRAW MOV of a recording, compared in full first.
- **MCRAW MOVs are RAW clips**: they play, develop, export, trim and mount like an MCRAW.
- **Setup window**: on a new Mac, MCVault opens with four short pages for your footage, the permissions macOS asks for, phones
  and Resolve. Every page can be skipped. It is also in the Help menu.
- **Far less to install**: ffmpeg and what reads iPhones come with the app, and mounting DNG frames no longer needs macFUSE or a
  restart. Settings installs adb, for Android phones, and FUSE-T, for Magic Lantern clips.
- **Fixed:** RAW clips no longer need ffmpeg to play, and proxies use the decoder inside the app.
- **The decoder comes with the app**, a modified mcraw4vulkan, so RAW clips play with nothing else to install.
- **Live scrubbing**: drag the timeline and the picture follows.
- **MCRAW OFX**: send MotionCam's links and MOVs to Resolve with the plug-in in place, on the Color or the Fusion page,
  as shot or starting from your Develop settings, as a finished picture or in DaVinci Intermediate.
- **One Send window for everything**: it shows how each clip travels and asks only what applies to it.
- **One drive for all mounted clips**, in a `MCVault` folder in your home folder. Quicker for large batches, and mounting by Resolve project or timeline. MCVault says
  so when macOS is waiting for your permission.
- Sends to Resolve show each step, and long sends are no longer cut off.
- **Fixed:** the sound of mounted clips no longer goes silent in Resolve after the clips were unmounted and mounted again. It plays from a
  copy on the Mac, which is deleted when you unmount and put back when you mount.
- Settings has three pages, and remembers how RAW clips usually open in Resolve.
- **Fixed:** portrait movies no longer arrive in Resolve lying on their side.
- **Fixed:** the Magic Lantern reader is built for macOS 14 and later, like the rest of the app.

## 0.8.0 — 22 December 2026

- **Android phones over Wi-Fi**: pair with Wireless debugging (Android 11 or later) by scanning a QR code, typing a
  pairing code, or reconnecting a phone paired before. Use the Wi-Fi key above Locations, or File → Connect a Phone
  over Wi-Fi. A phone on Wi-Fi browses, previews, copies and offloads as it does on the cable, and keeps its receipts
  and colour from the cable. A phone on both is listed once, on the cable.
- **Fixed:** a copy or offload to a drive that is not plugged in now stops before it starts and says so, instead of
  failing on every file with "permission denied".
- The stock camera source now starts off every time a phone connects, and is no longer remembered.

## 0.7.1 — 20 December 2026

- **A new app icon**, redrawn to match the app's new look.
- The Pick and Reject keys now say Pick and Reject. Their shortcuts, P and X, show when you point at them.
- **Fixed:** Send to Resolve no longer warns that frame rates differ when every clip is the same rate.

## 0.7.0 — 20 December 2026

A new look for the whole app, iPhone support, Blackmagic Camera footage, and grading for log clips as well as RAW.

- **A new look for the Library**: keys, screens and dot displays, in dark only. Each drive and phone has its own colour,
  which follows its clips through the sidebar, the grid and the details, and shows which clips have a second copy and
  which are the only one. Right-click a location to change its colour.
- **Labels when you point at a key**: its name, its shortcut, and why it cannot be used when it is dark.
- **The large viewer** has a dot timecode and ruler, sliders that light up from where they rest, and zoom up to 400% on
  its own switch. Double-click a slider to reset it.
- **Fixed:** Stop in the large viewer now goes back to the first frame, as it says.
- The phone page's inspector matches the library's, with Pick and Reject keys on it. Settings moved to the top right.
- Keys light up in their own colour under the pointer, and the filter, sort and tag menus match the rest of the app.
- **Copies filter**: show only the clips that exist in one place, or only those with another copy.
- Mount, Unmount and Reveal in Finder are now in the right-click menu.
- **Auto and a grey picker in Develop**: Auto sets the white balance from what looks grey in the frame, or the exposure
  from how bright it is. With Pick grey, click anything white or grey in the picture and its tint is removed. Both
  move the ordinary sliders, so you can adjust from there, and both work on RAW and log clips.
- **Auto for many clips at once**: select clips in the library and press ⇧⌘U, or use the right-click menu. Each gets its own
  white balance and exposure, other sliders are kept, and one Undo Grade Change puts them all back.
- **Sony S-Log3 and ARRI LogC4**: DirectLog clips in these logs now play developed, and can be graded and exported. An
  S-Log3 clip whose name does not say S-Gamut3 or S-Gamut3.Cine is left as recorded.
- **Blackmagic Camera footage**: clips shot with Blackmagic's phone app are found on a connected phone and in your
  folders, filed by shooting day, and listed with their ISO, shutter, lens, device and colour. Samsung Log and
  Apple Log clips can be graded in Develop and exported; clips in other formats play as recorded.
- **Pick and reject on the phone**: while browsing a phone, P picks, X rejects and U clears, as in the library. Filter to either, or
  select all picks to copy them or all rejects to delete them. Marks are remembered, and copied clips arrive with theirs.
- **Fixed:** marking a clip out of a Picks or Rejects filter no longer skips the next clip.
- **Delete from Phone**: drop bad takes while reviewing them on the phone page, without copying them first. Use the
  Delete button, the right-click menu or ⌘⌫. MCVault asks first and says which files are not in your library.
- **iPhone support**: an iPhone on a cable or the same Wi-Fi network appears beside Android phones and opens the same page. MotionCam and
  Blackmagic Camera clips can be browsed, previewed and copied, filed by shooting day. The cable
  is used whenever it is plugged in. A copy cut short by a loose cable is tried again and never left half-finished. Needs the free
  `libimobiledevice` tools.
- **Offload for iPhone**: clips, photos and videos can be copied, verified and then deleted from an iPhone in one step. Each file is read
  twice and deleted only when both readings match, with a receipt for every batch. Live Photos and edited photos are
  copied but stay on the iPhone, because deleting one would also delete its motion or its edits.
- **An iPhone's own photos and videos**: turn on “Photos and videos (camera roll)” in the phone page's options to
  browse, preview, copy or delete them beside your other clips. They are copied as shot and filed by capture day. Needs the
  cable, with the iPhone unlocked. Screenshots and the motion part of Live Photos are left out.
- **Offload for the phone's own camera roll**: stock videos and stills can now be offloaded like other clips. Each is
  deleted from the phone only after a fresh copy matches its size and MD5, and every batch writes a receipt.
- **The phone page now works like the library**: the same filter strip, contact sheet with every picture at its true
  shape, list grouped by shooting day, page controls and arrow keys. Copy and Offload stay pinned at the foot of
  the side panel.
- **Show only videos or only photos** on the phone with the new Type filter. Each camera has its own tick box
  beside it; ⌥-click one to see only that camera.
- **Develop and graded exports for DirectLog**: clips recorded in ARRI LogC3, Panasonic V-Log or Apple Log now get
  the same sliders, Looks, copy and paste, graded thumbnails and movie export as RAW. Grading works on the file's
  own log values, so highlights brighter than Apple Log can hold are kept.
- **Fixed:** MotionCam clips recorded as CineForm, as an iPhone does, now get thumbnails in the library, and iPhone
  clips show which phone shot them.
- **Fixed:** DirectLog frame counts now come from the file, so the timeline no longer runs past the last frame when
  the sound is longer than the picture.
- **Send to Resolve brings your review with it**: picks and rejects as flags, labels as clip colours, tags and
  ratings as keywords, and notes as comments. Anything already set on a clip in Resolve is kept.

## 0.6.0 — 15 December 2026

Grade MotionCam RAW clips and export finished movies, review every clip in one large viewer, and choose where
exports are saved.

- **Develop**: white balance, exposure, tone, clarity and colour for RAW clips in the expanded viewer. The
  recording is never changed; grades can be copied, pasted and reset, and graded clips are marked.
- **Graded movie export** with sound, as HEVC 10-bit, ProRes 422 HQ or ProRes 4444. A Look that is on at export
  is included.
- **DNG stills carry the grade** as raw settings, leaving the sensor data untouched.
- **Expanded viewer for every kind of clip**, with Review and Develop tabs, arrow-key stepping, 100% zoom and
  Full or Half resolution for RAW.
- **Settings** gathers export locations, proxies, the decoder and the cache. DNG stills and graded movies can be
  saved next to the clip or in a folder of your own.
- **Send to Resolve** lays clips out in the order they were shot.
- **Update checks** repeat while the app is open, show in the sidebar, and say so when they could not be made.
- **Fixed:** moving a clip to a folder that already has an identical copy now completes instead of being skipped.

## 0.5.0 — 7 December 2026

A new Aperture interface, Apple Log looks for preview, and the phone's stock camera in the same gallery as
MotionCam.

- **Aperture**: a graphite contact sheet with a true-aspect grid, list and calendar; tools under the picture,
  review and organise before the metadata, and Send always reachable. The signal accent is MotionCam blue.
- **Looks**: import `.cube` LUTs built for Apple Log and audition them in the player. Preview only — posters,
  proxies and Resolve handoffs keep the standard look; looks are never bundled or sent.
- **Expanded player as a sheet**, and closing it stops the sound.
- **DNG still saves confirm where the file went**; scrubbing is smoother after a clip has played through.
- **Both MotionCam phone folders** are listed together, with percentage, speed, bytes and time left during a
  copy.
- **Stock camera**: enable it per phone and its video and stills join the phone gallery, marked STOCK, with
  the same selection and previews. Copy only, filed by shooting day.
- **Send to Resolve** now carries stock video and stills too, mixed with RAW, MLV and DirectLog.

## 0.4.0 — 4 December 2026

Magic Lantern MLV recordings now sit in the same library as MotionCam footage, and Send to Resolve handles
every format MCVault catalogues.

- **MLV clips can be catalogued, searched and sorted.** Their date comes from the file; their posters are
  desqueezed using the clip's own sampling, so an anamorphic frame is no longer a narrow strip.
- **Mount an MLV clip as a DNG sequence** for Resolve, from the inspector or the context menu. The mount lives
  under one stable folder, so Resolve can keep pointing at it. MCVault develops its own neutral DNGs rather
  than borrowing another app's warmer ones.
- **Send to Resolve now covers every kind of clip**, not only MLV: RAW and MLV as DNG sequences, DirectLog as
  the movie it already is. Send into the project already open, or start a new one. Anamorphic clips are
  desqueezed, rotation is applied, and camera audio is linked and trimmed to the picture.
- **MLV audio stays in sync**, and a stale mount can no longer feed an old waveform to a new send.
- **Moving or copying an MLV files it under its shooting day**, like the other formats, instead of leaving it
  loose beside the dated folders.
- **Copy sits beside Move.** A verified duplicate keeps the original in place, carries ratings, labels, tags,
  notes and rotation across, and can be undone while the copy is untouched.
- **The library reconciles with the disk.** Clips deleted in Finder stop being counted and listed; a banner
  offers to forget them without touching anything on disk.
- **A clip the decoder reads short is labelled** with a warning triangle rather than the offline-disk glyph.
- **A refused unmount is a sheet**, naming the app holding the frames, instead of a message hidden behind a
  volume warning.
- **Fixed:** MCRAW clips sent to Resolve could arrive upside down; the rotation now matches Resolve's
  direction.

## 0.3.5 — 2 December 2026

Unmounting a DNG sequence now says why it was refused, instead of appearing to do nothing.

- **The app holding the frames is named.** macOS will not unmount a disk another app has open, and editors
  usually do: DaVinci Resolve keeps a clip's frames and audio open while it is in a media pool. The unmount
  now reports that instead of discarding it.
- **Unmounting runs in the background**, with the button reading *Unmounting…*, rather than blocking the
  window for several seconds.
- **A successful unmount confirms itself**, so success and silence look different.
- **Unmounting one sequence can no longer unmount every sequence**: the fallback that did that is gone.
- **The command line reports the same verdict**, naming the app that is holding the mount.

## 0.3.4 — 2 December 2026

Opening a drive that is not in the library now tells you what MCVault knows about it, and reads it only when
you ask.

- **A drive selected before it is in the library opens a page** instead of starting a long scan: *This disk
  hasn't been scanned yet*, with a **Refresh** button that reads it and adds what it finds.
- **A drive that was read and held nothing says so** — *No footage was found on this disk* — so an empty
  result looks different from a scan that never happened. Refresh is still there for footage copied on since.
- **A drive that cannot be read is not recorded as empty.** The page says the drive could not be read and
  gives the reason.
- **A drive being read shows its progress on its own row** in the sidebar, as well as in the progress line.
- **A drive found empty stays marked as empty** between launches, so it is not mistaken for one never tried.

## 0.3.3 — 2 December 2026

- **A drive can be removed from the library.** Right-click it under Locations → *Remove from Library…*; the
  confirmation counts the clips and bytes that leave and says that nothing on the disk is touched. A drive
  that is still attached stays listed as one to read, so bringing it back takes a click. The startup disk
  cannot be removed, and neither can anything while a scan, a move or a phone copy is running.

## 0.3.2 — 30 November 2026

- **A drive plugged in after the first run can be added.** File ▸ *Catalogue a Drive or Folder…* (⌘O), or the
  **+** beside the Locations header, opens the folder picker at any time.
- **Attached drives that hold nothing in the library are listed in the sidebar**, ready to catalogue in one
  click. Leftover mount points from ejected disks are ignored.

## 0.3.1 — 30 November 2026

- **A renamed drive reads the same everywhere**: the browser's header and the clip distribution chart use the
  name you gave it, not the raw volume name.
- New screenshots on the website, from a demo library.

## 0.3.0 — 30 November 2026

- **Cull from the keyboard.** `X` rejects the clip under the cursor and moves on, `⇧X` or `P` picks, `U`
  clears the flag. The keys stand down while you type in a search field or a tag, the cursor stops at the last
  clip instead of wrapping, and the browser scrolls to keep it in view.
- **A rejected-clip view shrinks as you work**: filter to Rejects and the list closes up behind you.
- **Delete a folder**, from the File menu or its context menu, with a confirmation that counts the clips and
  bytes inside. *Put Back Last Folder* restores it and re-indexes what it finds. The startup disk is refused.

## 0.2.0 — 29 November 2026

- **DirectLog clips can be shown developed.** ARRI Log C3 and Panasonic V-Log are converted to Rec.709,
  toggled in the player and the inspector. A technical conversion: no tone mapping, no look beyond it.
- **DirectLog previews play** for CineForm and APV clips, which previously showed a black frame.
- **Rename a folder** and the library follows: ratings, labels, tags, notes and cover pictures stay with the
  clips inside it.
- **Delete to the Trash**, with *Put Back Last Deletion*. Culling from the thumbnail, plus *Move N Rejected to
  Trash…* acting on the view you are looking at, naming that view and confirming that hidden clips are
  untouched.
- **Permanent deletion** for when the space is the point: it asks you to type DELETE, rechecks every file, and
  only ever removes what you picked — never the Mac's Trash.
- **Phone previews** switch without closing the first, and the picture lives in the inspector column.

## 0.1.0 — first release

A Mac app for cataloguing, reviewing and organising video shot with MotionCam.

- The decoder engine installs and updates from inside the app, with no administrator password.
- One library for both capture modes: RAW video (`.mcraw`) and DirectLog (`.mov`), each labelled, with a
  filter to separate them.
- List, grid and calendar views; a cover picture for every clip; playback with sound and a scrubber.
- Ratings, picks and rejects, colour labels, tags and notes; search and filters by camera, lens, frame rate,
  resolution, tag, rating, flag, shooting day, media type and proxies; saved views.
- Proxies in two flavours — ready to post, or matched to the raw for toggling in DaVinci Resolve.
- RAW clips mountable as DNG sequences for Resolve, and single-frame DNG export.
- Moves that file each clip into its shooting-day folder, duplicate detection across drives, and graceful
  handling when a disk is unplugged.
- Android phone offload over USB, filed by date.
- `mcindex`, a headless command line over the same catalogue.
