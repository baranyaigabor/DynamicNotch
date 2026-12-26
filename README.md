<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/logo-white.svg">
  <img src="DynamicNotch/Resources/Assets.xcassets/AppIcon.appiconset/icon_256x256@1x.png" width="180" alt="DynamicNotch">
</picture>

# DynamicNotch

**A native Dynamic Island for every Mac, with or without a notch.**

![macOS](https://img.shields.io/badge/macOS-15.4_–_27-00E5FF?style=for-the-badge&logo=apple&logoColor=white&labelColor=0B0B12)
![Swift](https://img.shields.io/badge/Swift-6-FF6B35?style=for-the-badge&logo=swift&logoColor=white&labelColor=0B0B12)
![Free](https://img.shields.io/badge/100%25-Free-B35CFF?style=for-the-badge&labelColor=0B0B12)
![SIP](https://img.shields.io/badge/SIP-ON-39FF88?style=for-the-badge&labelColor=0B0B12)
![Idle](https://img.shields.io/badge/Zero-Idle-FF4FD8?style=for-the-badge&labelColor=0B0B12)

<img src="assets/screenshots/notch-home.png" width="760" alt="Home with player and calendar">

</div>

## Features

| | |
| :--- | :--- |
| 🎵 **Now Playing** | Shows whatever is really playing, browser videos included. Cover, seek bar, output picker and optional synced lyrics |
| 📅 **Calendar** | Endless day wheel, daily events and a one-click **Join** for Zoom, Meet and Teams |
| 📥 **Shelf** | Opens when you drag a file. Keep references, preview with Quick Look, drag them out again |
| 📡 **AirDrop** | Drop files on the zone to open the native AirDrop sheet |
| ⏱ **Timer** | Presets and scroll wheels for any length, like on the Apple Watch. Rings with a bell and a buzz on your trackpad, for up to a minute |
| 🟢 **Live Activities** | Timer, downloads, meeting countdown, camera, microphone and screen recording |
| 🔊 **System feedback** | Volume, brightness, charging and Bluetooth devices |
| ✨ **Siri and Spotlight** | Docks the system panel below the notch, with a colored aura for Siri |
| 🖥 **Every display** | Measures the real notch, or uses your Mac model's size on external monitors. Can also float as an island |

<div align="center">
<img src="assets/screenshots/notch-shelf.png" width="49%" alt="Shelf"> <img src="assets/screenshots/island-home.png" width="49%" alt="Floating island">
<img src="assets/screenshots/notch-split.png" width="49%" alt="Two activities"> <img src="assets/screenshots/island-siri.png" width="49%" alt="Siri aura">
<img src="assets/screenshots/notch-timer.png" width="49%" alt="Custom timer with scroll wheels">
</div>

<div align="center">
<img src="assets/screenshots/settings.png" width="420" alt="Settings window">
</div>

<!-- Demo GIF: record one and place it at assets/demo.gif
<p align="center"><img src="assets/demo.gif" width="760" alt="Demo"></p>
-->

Images are rendered from the app's own views with sample data.

## Install

**Release:** download the app from [Releases](https://github.com/baranyaigabor/DynamicNotch/releases) once the first version is published, then move it to Applications.

**Build from source** (Xcode 26 or newer):

```sh
git clone https://github.com/baranyaigabor/DynamicNotch.git
cd DynamicNotch
open DynamicNotch.xcodeproj   # then press Run
```

The project signs ad hoc, so no developer account is needed. macOS then forgets the Accessibility permission after each rebuild. `Config/Signing.xcconfig` explains how to use your own identity. After editing `project.yml`, run `xcodegen generate`.

## Controls

| Action | Result |
| :--- | :--- |
| Hover or click the notch | Open |
| Gear / power icon | Settings / quit. There is no menu bar item |
| Open the app again | Opens the notch |
| Swipe left / right with two fingers | Switch between Home and Shelf |
| Swipe down / up | Open / close |
| Swipe over the calendar | Go through the days, without a limit. The arrows jump a week |
| Trackpad tap | Felt when the pointer enters the notch, on swipes, over a drop zone and when changing days. Can be turned off |
| Click a shelf file, or press Space on it | Quick Look |

## Permissions

Everything is optional. Without a permission only that feature is missing.

| Permission | Used for |
| :--- | :--- |
| Calendar | Events and meeting countdown |
| Accessibility | Docking Siri and Spotlight, mirroring menu bar Live Activities |
| Bluetooth | Connection and battery of headphones |
| Downloads folder | Download progress |
| Automation | Control of Music and Spotify while macOS directs media keys elsewhere |

The only network feature is **Lyrics**, off by default. When on, it sends the title, artist, album and length of songs from music apps to [lrclib.net](https://lrclib.net). Browser titles are never sent. Camera and microphone indicators read only the "in use" flag and never open the device.

## Performance

Nothing polls. Every source is a system callback, and repeating animations run in the macOS render server.

| State | CPU | Memory |
| :--- | ---: | ---: |
| Idle | 0.0 % | 21 MB |
| Music in the compact island | 0.2 % | 23 MB |
| Siri aura | 0.0 % | 25 MB |
| Home open, paused | 0.0 % | 37 MB |

Measured over 25 seconds on an Apple M5 Pro with three displays and macOS 27.2.1, using an optimized build. CPU is the app's own process, without WindowServer. The media helper process adds about 7 MB. Over 20 open and close cycles at 144 Hz, 99.5 % of frames were on time.

## Known limits

- Playback data, brightness, screen recording detection and headphone battery rely on private macOS interfaces. If one changes, that feature turns itself off.
- Mirroring menu bar Live Activities is experimental and off by default.
- macOS accepts media commands for one player at a time. If another app is the one playing, its play button brings that app to the front instead. Music and Spotify are always controlled directly.
- Notch sizes for Macs with a closed lid come from published measurements. The 15-inch Air has none yet and uses the default.
- macOS keeps showing its own volume and brightness display as well.

## Credits

[mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) by Jonas van den Berg (BSD 3-Clause) provides playback data. The feature set is inspired by [boring.notch](https://github.com/TheBoredTeam/boring.notch), no code was taken from it.

## License

[MIT](LICENSE)
