# MCVault 0.9.0

Film stocks, in and out points, live scrubbing, a faster way into Resolve, and much less to install.

## Less to install

- **RAW, log and ordinary movies work straight away.** The decoder and ffmpeg now come with the app.
- **No macFUSE.** Mounting DNG frames uses file sharing built into macOS, with no system extension and no restart.
- **iPhones need no extra tools**, so no Homebrew and no Terminal command.
- **Settings installs the rest:** adb for Android phones, and FUSE-T for Magic Lantern clips.
- **A short setup window** covers your footage, macOS permissions, phones and Resolve. You can skip any of it.

## Film and grading

- **Film stocks and prints**, with halation, grain and diffusion, using the free [Spektrafilm](https://spektrafilm.114c.de)
  plug-in (0.6 or later, installed separately).
- **Standard, Film or LUT for each clip.** "Looks" are now called LUTs.
- **Stills as JPG or PNG**, with your grade, film or LUT. RAW clips save a DNG too.
- **Reset Grade** for one clip or a whole selection, with undo.
- **Rec.709 thumbnails** instead of flat or muted ones. Your existing thumbnails are remade in the background.

## Playback and trimming

- **Live scrubbing.** Drag the timeline and the picture follows.
- **In and out points.** Press `I` and `O`. Playback and Resolve timelines use just that part, and exports can.
- **Trim RAW clips** to a smaller `.mcraw`. Every frame is copied as it is and checked, and the original stays unless you choose
  to move it to the Trash.
- **MotionCam's MCRAW MOVs are now RAW clips.** Play, grade, export, trim and mount them like an MCRAW.
- **Remove Duplicates and Links** finds recordings you store both ways, compares them in full, and keeps the one you choose.

## DaVinci Resolve

- **Send with MCRAW OFX.** Clips with a MotionCam link or MCRAW MOV can go to Resolve without mounting. Your white balance, exposure
  and film can go along, and you can still change them there. Choose a finished Rec.709 picture or DaVinci Intermediate.
- **One drive for all mounted clips**, in a `MCVault` folder in your home folder. Large batches mount much faster.
- **Mount by project.** Bring back every clip a Resolve project or timeline needs in one go.
- **One Send window** shows how each clip travels, and its progress.

## Fixed

- Mounted clips no longer lose their sound in Resolve after being unmounted and mounted again.
- Portrait movies no longer arrive in Resolve on their side.
- The Magic Lantern reader now runs on macOS 14 and later. The one in 0.8.0 needed a newer macOS.

## Good to know

- **Contrast, LUTs and other Develop changes do not go to Resolve.** DNG frames and log movies arrive as shot. Colours sent with
  MCRAW OFX come close to MCVault's, but are not identical.
- **Leave "Use GPU" off on the MCRAW OFX node** where MCVault turned it off. Resolve can crash when it reopens a project with it on
  (MCRAW OFX 0.61.00).
- **Film effects are heavy.** Halation, grain and diffusion play at half size and export more slowly. Exports are always full size.
- **Mount clips again after restarting your Mac.** The first time, macOS may ask about files on a network volume. Choose **Allow**.
- **AV1 movies do not play.**
- **FUSE-T** is made by others and free for non-commercial use only.

## Installing

Requires Apple silicon and macOS 14 or later. Send to Resolve needs DaVinci Resolve Studio.

Open **MCVault-0.9.0.dmg** and drag MCVault into Applications. If you are updating, replace the old copy. Your library, ratings
and grades stay.

MCVault is not notarised by Apple, so macOS warns you the first time. Close the message, then:

- **macOS 15 or later:** System Settings → Privacy & Security → **Open Anyway**.
- **macOS 14:** right-click the app and choose **Open**.

## Included software

These are separate programs inside the app, with their source code attached below: a modified
[mcraw4vulkan](https://github.com/nate808-gh/mcraw4vulkan) by nate808-gh (GPL-3.0), mlvhelper (GPL-3.0),
[FFmpeg](https://ffmpeg.org) 9.1 and [libimobiledevice](https://libimobiledevice.org) 1.4.0 (LGPL 2.1). Please report problems with
the decoder to MCVault, not to its author.
