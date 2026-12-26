# Windows and Linux versions — to-do

Draft, 23 December 2026. Status: **to-do, not started.** Nothing here is built. This records what a Windows
or Linux version of MCVault would take, so the work can be picked up later.

## What the app is made of now

| Part | Size | Built with | Windows | Linux |
|---|---|---|---|---|
| `MCRAWCore` (catalogue, offload, moves, looks, MCRAW/MLV reading) | ~17,600 lines | Mostly Foundation; SQLite; a few Apple frameworks | Mostly ports | Mostly ports (Swift is most mature here) |
| `mcindex` (command-line tool) | ~4,000 lines | Foundation; Metal and AVFoundation for grading and proxies | Ports once the core does; Metal paths need replacing | Same |
| `MCVaultApp` (the interface) | ~23,800 lines | SwiftUI and AppKit throughout | **Rewrite** | **Rewrite** |

Neither SwiftUI nor AppKit exists on Windows or Linux. Roughly two-fifths of the code would come across with
modest changes; the interface is the bulk of the work on both.

## The decoder engine is already cross-platform

`mcraw4vulkan` (copy in `research/mcraw4vulkan`) supports macOS, Linux and Windows. Its virtual DNG mounts use
macFUSE on macOS, **FUSE3 on Linux** and **ProjFS on Windows**, and it has Linux and Windows packaging inputs.
MCVault's engine installer, `Sources/MCRAWCore/Engine.swift`, only looks for the `macos-universal.pkg` release
asset and macOS install paths. It would need to find and install the Linux or Windows build instead.

## Apple-only pieces and their replacements

| Piece | Where | Windows | Linux |
|---|---|---|---|
| Interface | all of `MCVaultApp` | Web interface (Tauri) or WinUI | Web interface (Tauri) or GTK (adwaita-swift) |
| GPU grading and preview | `MetalFrameRenderer.swift`, Metal views, `mcindex` grade/export | Vulkan or Direct3D, or hand grading to the engine | Vulkan, or hand grading to the engine |
| ProRes export, proxies, posters, audio | `GradedExport.swift`, `RawProxyBaker.swift`, `PosterGenerator.swift`, `ClipAudio.swift`, `StockIndex.swift`, `FramePresenter.swift` (AVFoundation, VideoToolbox, CoreImage) | ffmpeg (`prores_ks`): slower, files differ slightly from Apple's encoder | Same |
| iPhone import | `IPhoneRoll.swift` (ImageCaptureCore, IOKit) | libimobiledevice tools the app already calls; needs Apple's device drivers (Apple Devices / iTunes) | libimobiledevice + `usbmuxd`: native, the best-supported platform for it |
| Android | `adb`, including Wi-Fi | Works as on macOS | Works as on macOS; needs udev rules for USB |
| File operations | `FileOps.swift`, `ClipMover.swift` (Darwin), 33 `/Volumes` references | Drive letters; Windows copy, trash, drive detection | `/media`, `/run/media` mounts via udisks; freedesktop trash; reflink copies on Btrfs/XFS |
| Finder and system integration | 19 `NSWorkspace` uses across 11 files | Explorer / shell APIs | `xdg-open`, D-Bus |
| Send to Resolve | `ResolveSend.swift`, `Resources/resolve/mcvault_send.py` | Works; paths and launch change | Works for Studio. **Free Resolve on Linux can't decode H.264/H.265 or AAC**, so exports for it should be ProRes and PCM |
| Hashing | `CryptoKit` | swift-crypto | swift-crypto |
| Packaging | `scripts/bundle-app.sh`, DMG | MSIX or signed installer; code-signing certificate | AppImage, `.deb`/`.rpm`, or Flatpak (Flatpak's sandbox gets in the way of USB, `adb` and FUSE) |

## Linux compared with Windows

Linux is the easier of the two:

- Swift on Linux is mature and officially supported, and Foundation there is close to complete.
- The phone tools (libimobiledevice, `adb`) and FUSE are native, and the engine already targets them.
- On this Mac, the core and `mcindex` can be compiled and tested for Linux in a container or an ARM Linux VM.
  Windows needs a real PC or a Windows-on-ARM VM.

Linux has its own costs:

- There are many distributions and desktops to test on (GNOME and KDE at least).
- Vulkan drivers vary, especially for NVIDIA versus AMD/Intel.
- Free Resolve has the codec limits noted above.
- The audience is smaller than for Windows.

## Recommended approach

1. **Spike: compile `MCRAWCore` and `mcindex` for Linux** with stubs where Apple frameworks were. This is the
   cheapest way to see exactly what breaks, and it can run on this Mac in a container.
2. Repeat the spike for Windows.
3. Replace the stubs with the replacements above (ffmpeg export, libimobiledevice iPhone import, file ops,
   the engine installer).
4. Build one shared **web-technology interface (Tauri)** for both systems over the Swift core. The website's demo
   already reproduces the app's look in HTML and CSS. The Mac keeps its native SwiftUI app.

Rough size: a few weeks for the core and CLI on the first platform, less for the second; one to two months
for an interface at today's Mac level. Real-phone testing needs real hardware on each system.

Throughout: keep the Mac app untouched, and do each spike on its own branch.
