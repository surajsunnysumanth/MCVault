# Third-party notices

MCVault is MIT-licensed. It uses, and in two cases includes, other people's programs; those components keep their
own copyright and licence. Nothing here is a claim of authorship over them.

## mcraw4vulkan — the RAW decoder

- **Project:** mcraw4vulkan — GPU decoding of MotionCam `.mcraw` files
- **Author:** nate808-gh
- **Source:** https://github.com/nate808-gh/mcraw4vulkan
- **Licence:** GNU General Public License v3.0 — Copyright (C) 2026 nate808-gh
- **How MCVault uses it:** as a **separate program**, invoked as a process and included at
  `MCVault.app/Contents/Resources/Engine/mcraw4vulkan.app`. No mcraw4vulkan source code is linked into MCVault.
- **Modified:** the included copy is version 0.9.8-mcvault.2, a modified version of 0.9.8 Beta made for MCVault in
  December 2026. It is not an official release, and problems with it should be reported to MCVault. What changed is
  listed in its `Contents/Resources/legal/MODIFICATIONS.md`, beside the licence and its own third-party notices.
- **Source of the modified version:** published with the release as `mcraw4vulkan-0.9.8-mcvault.2-source.tar.gz`.

Because the two are separate programs communicating through a command line and pipes, MCVault's own code
stays MIT-licensed. If you redistribute the included decoder, its GPL-3.0 terms apply to it.

## mlvhelper — the MLV reader

- **Project:** mlvhelper, a small Magic Lantern MLV reader built for MCVault
- **Licence:** GNU General Public License v3.0
- **How MCVault uses it:** as a **separate program**, invoked as a process and bundled at
  `MCVault.app/Contents/Helpers/mlvhelper`. No mlvhelper source code is linked into MCVault. Its decoder was
  written against Magic Lantern's GPL-licensed MLV tooling and is treated as a derivative work, so it stays a
  separate GPL binary; the licence text ships beside it in the app.
- **Source:** the corresponding source is published with the release as `mlvhelper-0.1.0-source.tar.gz`.

## MotionCam

- **Project:** MotionCam / MotionCam Pro, the phone app that records `.mcraw` and DirectLog footage
- **Source:** https://www.motioncamapp.com/
- **Relationship:** independent. MCVault is not made by, endorsed by, or affiliated with the MotionCam
  developers. It is a tool for organising the footage MotionCam records.

## macFUSE

- **Project:** macFUSE, the user-space filesystem layer the original mcraw4vulkan uses to present a clip as a DNG sequence
- **Source:** https://macfuse.github.io/
- **Relationship:** not needed by MCVault, which mounts clips with macOS's own file sharing. MCVault does not install or
  modify it. The included decoder carries macFUSE's client library, unmodified, as
  its official release does; its licence is in the decoder's `Contents/Resources/mount-runtimes/macFUSE`. That
  licence does not allow bundling with commercial software without permission.

## FFmpeg

- **Project:** FFmpeg 9.1, by the FFmpeg developers, https://ffmpeg.org
- **License:** GNU Lesser General Public License, version 2.1 or later. Built without any GPL part. The licence text and the
  exact build settings are in the app, as `ffmpeg-LICENSE.txt` and `ffmpeg-BUILD.txt`.
- **Relationship:** the `ffmpeg` and `ffprobe` programs are included, unchanged, and run as **separate processes**. No FFmpeg
  code is linked into MCVault. A copy of MCVault built without them can install a build by Martin Riedl
  (https://ffmpeg.martin-riedl.de) from Settings, under the GNU GPL version 3.
- **Source:** published with the release as `ffmpeg-9.1.tar.xz`, and at https://ffmpeg.org/releases/

## adb

- **adb 37.0.3**, by Google, from the Android SDK Platform-Tools, under Google's
  [SDK terms](https://developer.android.com/studio/terms).
- **Relationship:** a **separate program**, not included. When the user chooses Install, MCVault downloads it from Google,
  unmodified, into its own folder.

## Colour work

The standard look's transfer function is Apple Log, reimplemented from Apple's published documentation.
Proxies are encoded with Apple's ProRes through AVFoundation. Both are system frameworks, not redistributed.
