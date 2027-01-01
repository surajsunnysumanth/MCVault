<!--
Not released yet. Remove this comment when publishing.
The release includes our changed decoder (scripts/build-decoder.sh, GPLv3) and ffmpeg (scripts/build-ffmpeg.sh, LGPL).
Attach both sources to the same release page: build/decoder/mcraw4vulkan-0.9.8-mcvault.2-source.tar.gz and
build/ffmpeg/ffmpeg-9.1.tar.xz.
-->
# MCVault 0.9.0

Film stocks inside MCVault, in and out points, scrubbing that follows your hand, a faster way to get RAW clips into
Resolve, and much less to install.

## Setting up

- **A setup window for a new Mac.** Four short pages: where your footage is, the permissions macOS asks for, phones, and
  Resolve. You can skip any of them. It opens by itself once, and is in the Help menu after that.
- **No macFUSE.** Mounting RAW clips as DNG frames now uses the file sharing built into macOS. There is nothing to install, no
  system extension to approve and no restart. If you have macFUSE, MCVault no longer uses it.
- **ffmpeg comes with the app**, so log clips, movies and proxies work at once. It does not read AV1 movies, which
  cameras and phones rarely record.

## Film and grade

- **Film.** With the [Spektrafilm](https://spektrafilm.114c.de) plug-in installed, Develop can put a clip on a film
  stock and print, with halation, grain and diffusion if you want them. The film shows in playback, on graded thumbnails
  and in exported movies, and can go along to Resolve. Stills show it in their JPG or PNG. It is not carried into proxies or DNGs.
  It needs Spektrafilm 0.6 or later.
- **Standard, Film or LUT for each clip.** The choice sits at the top of Develop, and each keeps its settings while you
  try another. What used to be called a look is now called a LUT, everywhere in the app. Clips you have not touched still
  follow the library's LUT.
- **Stills as pictures.** The Still key saves a JPG or PNG of what you see, film and LUT included, and the raw DNG with it. They go
  to a `Stills` folder beside the clip, or a place you choose in Settings.
- **Reset Grade** is in the right-click menu, for one clip or a whole selection. **Undo Grade Change** puts the grades back.
- **Thumbnails in Rec.709.** Clips without a grade used to have a muted thumbnail, and log movies a flat one. They now show
  the Rec.709 picture. MCVault makes your existing thumbnails again in the background, starting with the clips on screen;
  a large library can take an hour or more.
- **Log key in the expanded player.** Shows the flat recording without changing the clip.
- **Raw / Standard is now Bright areas: Soft / Clipped**, under Highlights, which is what it always changed.

## In and out points

- **Mark the part you want.** `I` and `O` set a clip's in and out points, in the library and the expanded player. `⇧I` and
  `⇧O` go to them, and `⌥X` clears them. You can also drag the brackets on the timeline.
- Playback loops the marked part. The list and the grid show its length. Exports can use just that part, with its sound,
  and a Resolve timeline gets just that part. All of the clip is still imported, so you can open the edit up again.
- Marking never cuts your files, and proxies stay full length.

## Trim RAW clips

- **Save space.** Right-click clips with in and out points and choose **Trim to In and Out…**, or press **Trim…** in the
  expanded player. MCVault writes a smaller `.mcraw` with just that part, and shows the sizes before it starts.
- Frames are copied as they are, with their sound, and every copy is checked. Ratings, tags, notes and grades go along.
- Keep ½ or 1 second extra at each end if you want room for transitions.
- Recordings stay where they are, unless you choose **Move to Trash**. They go only after every copy is checked, and you
  can put them back.
- MotionCam links and MOVs made from the full recording don't fit the trimmed clip. Make new ones in MotionCam's app, or
  send it to Resolve as DNG frames.

## Move and copy with links

- When clips you move or copy have MotionCam links or MCRAW MOVs, the folder window lists them with their size, and you choose
  what goes along. Links only keep working beside their MCRAW. MCVault remembers your choice, and uses it when you drag clips
  onto a folder. Undo puts everything back.

## Remove duplicates and links

- **Stop storing recordings twice.** Right-click a folder, a drive's top folder or a selection and choose **Remove
  Duplicates and Links…**. MCVault finds every MCRAW that is also inside an MCRAW MOV, and you choose which one stays.
- Each pair is compared in full before anything moves, and a pair that differs is kept. Files go to the Trash, and you can
  put them back. You can stop and carry on later.
- Links can be removed as well: all of them, or only those that no longer fit their MCRAW, after a trim for example.
- **An MCRAW MOV is now a RAW clip.** You can play, develop, export, trim and mount it like an MCRAW, with the same picture,
  so either one can be the copy you keep. It still opens in Resolve with MCRAW OFX. Ratings, tags and grades carry over.

## Playback

- **RAW clips play straight away.** The decoder now comes inside MCVault, so there is nothing to install. It is a modified
  version of [mcraw4vulkan](https://github.com/nate808-gh/mcraw4vulkan) by nate808-gh, and it is what makes live scrubbing
  and the single drive possible. A copy you installed before is left alone and no longer used.
- **Live scrubbing.** Drag the timeline and the picture follows, in the expanded player and in the panel on the
  right. Let go and the exact frame is there in about a quarter of a second, even far into a clip. DirectLog clips follow
  more slowly.

## DaVinci Resolve

- **MCRAW OFX.** MCVault finds the links and self-contained MOVs you make in MotionCam's own app and sends them to Resolve
  with the plug-in already in place, so nothing has to be mounted. MCVault uses the Color page, or Fusion for clips with a
  film; choose **Stabilize first** to use Resolve's stabilizer. Tiles are tagged OFX LINK or OFX MOV, and a filter finds
  them. For these clips the Send window asks:
  - **What should they start with?** As shot, or from Develop, which sets your white balance and exposure in the plug-in
    and your film in Spektrafilm, where you can still change them. You can also send single clips as shot. Contrast, LUTs
    and other Develop changes stay in MCVault. Colours come close to MCVault's, not identical.
  - **What should the picture look like?** A finished Rec.709 picture, or flat in **DaVinci Intermediate** with the
    DaVinci Wide Gamut, which looks flat until your project or a Color Space Transform converts it.
- **One Send window for everything.** Choose **Send to Resolve** for any mix of clips, from the button or the right-click
  menu. It shows how each clip travels. DNG frames and log movies arrive as shot, ready for Resolve's own controls, and
  the window says so when a clip has Develop changes that stay behind.
- **One drive for all your clips.** Mounting or sending DNG frames now uses a single drive instead of one for
  each clip, and is much quicker for large batches. Existing Resolve projects find their clips where they were.
- The first time you mount, macOS may ask whether MCVault can access files on a network volume. That is how it treats this
  drive. Choose **Allow**; MCVault waits for your answer, then carries on.
- **A folder of its own.** The drive is `MCVault` in your home folder. It used to be `mcraw4vulkan`; projects that read their
  frames from there still find them once the clips are mounted again.
- **Mount by project.** The Mounted window can mount or unmount everything a Resolve project or timeline needs, and clear
  what was left behind by a mount that died.
- **Sends show their progress.** Each step appears as it happens, then what arrived. A long send is no longer cut off
  while it is still working.

## Settings

- Three pages: General, App and plug-ins, and Storage.
- You choose how clips with a MotionCam link or MOV usually open in Resolve. The Send window starts on that, and changing
  it there affects only that send.

## Good to know

- **Fixed:** the Magic Lantern reader is now built for macOS 14 and later, like the rest of the app. The copy in 0.8.0 was
  built for a newer macOS.
- Halation, grain and diffusion are heavy. MCVault switches the player to half size when one is on; exports are always
  full size, and slower.
- **Fixed:** the sound of mounted clips no longer goes silent in Resolve after they were unmounted and mounted again. It plays
  from a copy on your Mac, which is deleted when you unmount and put back when you mount.
- **Fixed:** portrait movies no longer arrive in Resolve lying on their side.
- The plug-ins are made by others and installed separately. Settings shows which are present and where to get them.
- An export stops and says why if its LUT or film plug-in is missing, rather than leaving the look out.
- **Stabilize first** clips, and clips with a film, play and render more slowly than the rest. MCVault turns off **Use
  GPU** on their MCRAW OFX node, because Resolve can crash when it reopens a project with it on (MCRAW OFX 0.61.00). Leave it off when
  you save.

## Installing

Download **MCVault-0.9.0.dmg**, open it, and drag MCVault into Applications. Replacing an older copy is all an
update needs: your library, ratings, flags, grades and saved views carry across. The mounted disk image is labelled
**MCVault 0.9.0**, and its `VERSION.txt` records the build and release tag.

MCVault is signed locally but not notarised, so macOS warns you the first time you open it. Close that message, then:

- **On macOS 15 or later**, go to System Settings → Privacy & Security, scroll down and choose **Open Anyway**.
- **On macOS 14**, right-click the app and choose **Open**.

After that it opens normally, and RAW, log and ordinary movies play, export and mount. Only these need something more, and
both the setup window and **Settings → App and plug-ins → Tools to add** show what is missing:

- **adb**, for Android phones, installs with one click. It goes in MCVault's own folder and needs no password.
- [FUSE-T](https://www.fuse-t.org/), for Magic Lantern clips.
- **libimobiledevice**, for iPhones: `brew install libimobiledevice`, with [Homebrew](https://brew.sh).

Send to Resolve needs DaVinci Resolve Studio.

Requirements: Apple silicon, macOS 14 or later.

The decoder inside MCVault is a separate program under the GPL-3.0 licence. Its complete source is attached to this
release as **mcraw4vulkan-0.9.8-mcvault.2-source.tar.gz**. Please report problems with it to MCVault, not to its author.
FFmpeg 9.1 is included too, unchanged, as separate programs under the LGPL 2.1. Its source is attached as **ffmpeg-9.1.tar.xz**.
