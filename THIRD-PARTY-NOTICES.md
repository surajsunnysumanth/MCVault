# Third-party notices

MCVault is MIT-licensed. It uses, and in one case installs, other people's work; those components keep their
own copyright and licence. Nothing here is a claim of authorship over them.

## mcraw4vulkan — the RAW decoder

- **Project:** mcraw4vulkan — GPU decoding of MotionCam `.mcraw` files
- **Author:** nate808-gh
- **Source:** https://github.com/nate808-gh/mcraw4vulkan
- **Licence:** GNU General Public License v3.0 — Copyright (C) 2026 nate808-gh
- **How MCVault uses it:** as a **separate program**, invoked as a process. No mcraw4vulkan source code is
  included in, linked into, or modified by MCVault. MCVault can download a release of it and unpack it into
  its own folder at the user's request (Settings → Decoder engine), and otherwise uses whichever copy the
  user already has installed.

Because the two are separate programs communicating through a command line and pipes, MCVault's own code
stays MIT-licensed. If you redistribute mcraw4vulkan yourself, its GPL-3.0 terms apply to that copy — the
licence text ships inside the package.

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

- **Project:** macFUSE, the user-space filesystem layer mcraw4vulkan uses to present a clip as a DNG sequence
- **Source:** https://macfuse.github.io/
- **Relationship:** installed separately by the user, only needed for mounting clips as DNG sequences.
  MCVault does not install or modify it.

## Colour work

The standard look's transfer function is Apple Log, reimplemented from Apple's published documentation.
Proxies are encoded with Apple's ProRes through AVFoundation. Both are system frameworks, not redistributed.
