# MCVault 0.8.0

Android phones over Wi-Fi, and a clearer stop when the drive you copy to is not plugged in.

- **Android phones over Wi-Fi.** On Android 11 or later, turn on Developer options → Wireless debugging on the phone.
  Then click the Wi-Fi key above Locations, or choose File → Connect a Phone over Wi-Fi, and either scan the QR code
  or type the pairing code the phone shows. A phone paired before comes back by itself while Wireless debugging is on.
  On Wi-Fi the phone browses, previews, copies and offloads as it does on the cable. It keeps its receipts and colour
  from the cable, and a phone on both is listed once, on the cable. Allow MCVault on the local network when macOS asks.
- **Wi-Fi is slower than the cable.** On 2.4 GHz Wi-Fi expect a few MB/s; 5 GHz is much faster, and the cable is
  faster still. Wi-Fi suits picking and small copies; use the cable for a full day of RAW.
- **Fixed:** a copy or offload to a drive that is not plugged in now stops before it starts and says so, instead of
  failing on every file with "permission denied".
- The stock camera source now starts off every time a phone connects, and is no longer remembered.

New here? The [0.7.0 notes](https://github.com/surajsunnysumanth/MCVault/releases/tag/v0.7.0) cover the new look,
iPhone support, Blackmagic Camera footage and grading for log clips.

## Installing

Download **MCVault-0.8.0.dmg**, open it, and drag MCVault into Applications. Replacing an older copy is all an
update needs: your library, ratings, flags and saved views carry across. The mounted disk image is labelled
**MCVault 0.8.0**, and its `VERSION.txt` records the build and release tag.

MCVault is signed locally but not notarised, so macOS warns you the first time you open it. Close that message, then:

- **On macOS 15 or later**, go to System Settings → Privacy & Security, scroll down and choose **Open Anyway**.
- **On macOS 14**, right-click the app and choose **Open**.

After that it opens normally. RAW playback and grading RAW clips need the free `mcraw4vulkan` decoder, which Settings
installs for you. DirectLog `.mov` files play without it. Send to Resolve needs DaVinci Resolve Studio. Phones need
`adb` for Android (`brew install android-platform-tools`) or `libimobiledevice` for iPhone.

Requirements: Apple silicon, macOS 14 or later.
