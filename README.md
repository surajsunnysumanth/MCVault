# MCVault

A Mac app for sorting, grading and exporting video shot with MotionCam and the Blackmagic Camera app.

Your phone shoots cinema-grade footage, and this is where you sort it, judge it and get it into your
editor.

![MCVault's grid over a demo library spread across several drives, with a picked clip in the inspector](docs/screenshots/grid.png)

**Website:** <https://mcvault.nocturnalsun.co/> — the same story with the pictures in it.

*The screenshots show a demo library spread over several drives and shooting days, so nothing private is on
show.
[Grading a clip](docs/screenshots/develop.png) · [Large tiles](docs/screenshots/gallery.png) · [list view](docs/screenshots/list.png) ·
[calendar](docs/screenshots/calendar.png) · [a bulk selection](docs/screenshots/inspector.png) ·
[the phone gallery](docs/screenshots/phone.png) · [LUTs](docs/screenshots/looks.png).*

MotionCam is a phone app that records video straight from the camera sensor, before the phone applies its
own sharpening, smoothing and compression. The pictures are remarkable, but the files are large, the names
are just numbers, and an ordinary video player often cannot open them at all. MCVault is for filmmakers,
content creators and curious beginners who have started shooting this way and now have a drive full of
clips they cannot easily look through. It turns that drive into a library you can browse, rate and search,
and it helps you hand the good takes to DaVinci Resolve.

## Four kinds of footage, one library

MCVault understands four kinds of footage, and keeps them in one library.

**RAW video (`.mcraw`)** keeps the untouched data from the sensor for every frame, much like a digital
negative for each moment of a recording. It gives you the most freedom to change colour and brightness
later — what editors call grading — at the cost of very large files and a picture that has to be
"developed", the way a negative is, before it looks normal. Because the original data is kept, you can
return to it and develop the image differently later. The self-contained MOVs MotionCam makes from these
(`_MCRAW.mov`) hold the same recording, and MCVault treats them as RAW clips too.

**DirectLog (`.mov`)** takes another route: MotionCam develops and encodes the picture while you record, so
you get an ordinary movie file. It is saved as a flat-looking "log" image, which holds on to far more
detail in bright skies and dark shadows than the phone's normal video. The files are smaller and play
instantly, but the original sensor data is gone — you cannot re-develop the image afterwards.

**Blackmagic Camera (`.mp4`, `.mov`)** is footage from Blackmagic Design's phone app. MCVault recognises it by the
app's own file names and metadata, reads its ISO, shutter, lens and colour, and can grade clips recorded in
Samsung Log or Apple Log.

**Magic Lantern MLV (`.mlv`)** comes from Canon cameras running Magic Lantern, and holds the same kind of
untouched sensor data as RAW video. MCVault catalogues these recordings too, gives them a date and a
desqueezed poster, and can present them to Resolve as a DNG sequence for grading. MLV has no in-app player:
it is prepared for Resolve rather than played here.

They all sit side by side in the same library, with the phone's own camera video and stills beside them
when you bring those in, and every clip is labelled so you can tell which is which without remembering a
file extension.

## What you can do

**Look through your footage**

- Browse a whole drive as a list, a grid of thumbnails, or a calendar of the days you shot.
- Every clip gets a cover picture made automatically, so a folder of numbered files becomes something you
  can actually recognise.
- Play clips in the app with sound. Drag the timeline and the picture follows.
- **Mark in and out points.** Press `I` and `O` on a clip, and playback, exports and Resolve timelines use just that
  part. Marking never cuts the recording.
- **Trim RAW clips to save space.** Make a smaller `.mcraw` of just the marked part. Every frame is copied as it is and
  checked, and the full recording stays unless you choose to move it to the Trash.
- **Remove duplicates.** When a folder holds both an `.mcraw` and MotionCam's MCRAW MOV of it, keep the one you want. The
  two are compared in full first. Links can be cleared out too.

**Grade and export it**

- **Grade RAW, DirectLog and Blackmagic Camera log clips** in the expanded viewer: white balance, exposure, tone, clarity and colour. The recording is
  never changed. Copy a grade to other clips, or reset a whole selection.
- **Put a clip on film.** With the free [Spektrafilm](https://spektrafilm.114c.de) plug-in installed (0.6 or later), choose a film stock and print, with
  halation, grain and diffusion if you want them.
- **Or use a LUT.** Import `.cube` LUTs made for Apple Log and switch between them on the picture. LUTs stay on this Mac.
- **Export a finished movie** with sound, as HEVC or ProRes, with the grade, film or LUT you see.
- **Save a still** as a JPG or PNG of what you see. RAW clips save the DNG too.

**Judge and sort it**

- Rate clips, mark picks and rejects, and add colour labels, tags and notes.
- Cull from the keyboard: `X` rejects the clip under the cursor and moves to the next one, `P` or `⇧X`
  picks, `U` clears. With a Picks or Rejects filter on, the view updates underneath you as you go.
- Search by file name, lens, device or folder, and filter by camera, lens, frame rate, resolution, tag,
  rating, pick or reject, shooting day, media type (RAW, DirectLog, Blackmagic Camera, MLV, stock video or stills), and whether
  a proxy exists. Save any combination as a view to come back to.

**Keep it organised**

- Move clips into folders, with an optional rule that files each one under the day it was shot.
- Rename a folder and the library follows: the clips inside keep their ratings, labels, tags and notes.
- Move a whole folder to the Trash, with the sheet counting the clips and bytes that go with it, and put it
  back — re-indexed — if you change your mind.
- Cull a shoot. Mark the takes you do not want as rejects, filter to them, and send the batch to the Trash —
  or delete it permanently when you want the space back. Permanent deletion asks you to type DELETE, and only
  ever removes the files you picked; anything the filter is hiding stays where it is.
- Copy clips off an Android phone over a USB cable or Wi-Fi, filed by shooting day as they come off. Both MotionCam
  folders (DCIM and Documents) and the Blackmagic Camera folder are read together, and the copy reports speed, bytes and time left.
  For Wi-Fi (Android 11 or later), turn on Developer options → Wireless debugging on the phone, then use the Wi-Fi key
  above Locations and scan the QR code, or type the pairing code. Allow MCVault on the local network when macOS asks.
  The cable is usually much faster, and 5 GHz Wi-Fi is much faster than 2.4 GHz.
- Copy MotionCam and Blackmagic Camera clips off an iPhone the same way. It works over the cable or,
  with “Show this iPhone when on Wi-Fi” turned on in the Finder, over Wi-Fi. The cable is usually much faster. There is nothing to
  install: unlock the phone and tap Trust.
- **Delete bad takes straight from the phone** while reviewing them, without copying them first. MCVault asks
  before deleting and tells you which files are not in your library. There is no undo.
- **Pick and reject before you copy.** Mark files on the phone with the same `P`, `X` and `U` keys, then copy only the picks or delete
  the rejects. Copied clips keep their marks in the library.
- **Browse the phone the way you browse the library**: the same grid, list and filters. Show only videos or only
  photos, and tick which cameras are listed.
- **Bring the phone's own camera roll with it**, from Android or iPhone. Turn on the stock camera for a phone and its videos and stills
  join the same phone gallery, marked **STOCK**, and they are never mistaken for MotionCam recordings. Copy leaves the phone
  as it is. Offload asks first, then deletes each file from the phone once its copy matches in size and MD5.
- Unplug a drive without losing track: its clips stay in the library, marked as offline, rather than
  disappearing.
- Use `mcindex`, a command-line tool built from this repository, for the same cataloguing without the app,
  for scripts and large batches, and to find duplicate recordings even when the copies are on different
  drives.

## How it fits your edit

RAW files are heavy to edit with, so MCVault can make a proxy — a smaller stand-in copy of a clip — in two
flavours: "ready to post", with the app's own look already applied, or "matches the raw", made so that
Resolve can switch between the proxy and the original without the picture jumping. Proxies can live next to
your footage or in MCVault's own folder.

**Send to Resolve** carries any mix of clips into one timeline, in shooting order and with your picks, labels, ratings, tags
and notes. It needs DaVinci Resolve Studio. RAW clips can travel in two ways:

- **As DNG frames**, a series of standard raw photo files, one per frame. They arrive as shot, ready for Resolve's own RAW
  controls. MCVault puts all your mounted clips on one drive, in a `MCVault` folder in your home folder. It uses file sharing built
  into macOS, so there is nothing to install. After a restart, mount them again. You can mount or unmount everything a Resolve project needs at once.
- **With MotionCam's MCRAW OFX plug-in**, if you have made links or MCRAW MOVs of them in MotionCam's own app. Nothing has to be
  mounted, and your white balance, exposure and film can go along, still open to change in Resolve. They can arrive as a
  finished picture or in DaVinci Intermediate.

Log clips and other movies go as the original files, MLV clips as DNG frames, and photos as stills.

## Getting started

Download the latest [release](../../releases/latest), open the `.dmg`, and drag **MCVault** into your
Applications folder — replacing an older copy is all an update needs. The mounted disk image is labelled
with its version and carries a `VERSION.txt` with the build and release tag. It runs on any Apple-silicon Mac
with macOS 14 or newer.

The first time you open it, macOS will say it cannot check the app for malicious software — MCVault is
signed locally but not notarised, which needs a paid Apple developer account. Close that message. On
macOS 15 or later, go to **System Settings → Privacy & Security** and choose **Open Anyway**; on macOS 14, right-click
the app and choose **Open**. It will launch normally from then on.

The first time it opens, a short setup window asks where your footage is and offers the few extras. Everything needed to play, export and mount
RAW, log and ordinary movies comes inside the app.

<details>
<summary>Building from source (for the curious)</summary>

The full source is in this repository and builds with the Swift toolchain:

```sh
git clone https://github.com/surajsunnysumanth/MCVault.git
cd MCVault
./scripts/bundle-app.sh
```

A copy built this way has no decoder or ffmpeg inside, and **Settings** (`⌘,`) offers to install them. Live scrubbing and
mounting without macFUSE need the modified decoder: unpack its source from the [release](../../releases/latest) and see
`scripts/build-decoder.sh`, `scripts/build-ffmpeg.sh` and `scripts/build-iphone-tools.sh`.

</details>

## What it does not do yet

- It is not notarised by Apple, so macOS warns you the first time you open it (see Getting started).
- It runs on macOS only, not Windows or Linux.
- An iPhone cannot give a checksum, so Copy checks each file by size, and Offload reads each file twice before deleting it. Live Photos
  and edited photos are copied but stay on the iPhone. An iPhone's own photos and
  videos can only be read over the cable with the phone unlocked; anything kept only in iCloud is not listed.
- MLV clips are catalogued and prepared for Resolve, but MCVault does not play them in the app. They need
  [FUSE-T](https://www.fuse-t.org/), which Settings installs. It is free for non-commercial use only.
- Auto in Develop is a starting point: it judges one frame, and a scene with nothing white or grey in it needs your eye.
- Develop and graded exports are for MotionCam RAW, for DirectLog in ARRI LogC3 or LogC4, Panasonic V-Log, Sony S-Log3 or Apple Log, and
  for Blackmagic Camera clips in Samsung Log or Apple Log. Other phone makers' logs are named and play as recorded.
- Blackmagic Camera clips that have been renamed are not recognised.
- Only white balance, exposure and film go to Resolve, and only for RAW clips sent with MCRAW OFX. Everything else arrives as shot.
  Proxies do not carry a grade.
- Send to Resolve does not work with the free version of Resolve. Drag the files in yourself.
- AV1 movies do not play.
- MCVault accepts `.cube` files made for Apple Log. LUTs for other log formats are refused rather than guessed at.

## Feedback, licence and credits

MCVault is young, and the most useful thing you can do is tell us how it works with your footage: what
helped, what confused you, and what you reached for and could not find. Please open an issue.

Licence: MIT. See [LICENSE](LICENSE).

Credits: MCVault is an independent tool, not affiliated with MotionCam or with the decoder it uses.
MotionCam is a separate app made by its own developers. RAW playback and proxies use
[**mcraw4vulkan**](https://github.com/nate808-gh/mcraw4vulkan) by **nate808-gh**, a separate GPL-3.0 program; the
copy bundled with the app is modified, and its source is on the release page. Movies are read with [**FFmpeg**](https://ffmpeg.org), and iPhones with
[**libimobiledevice**](https://libimobiledevice.org). Both come with the app, under the LGPL 2.1. MLV support uses **mlvhelper**, a separate GPL-3.0 reader bundled with the
app — see [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) for the full, specific attribution.
