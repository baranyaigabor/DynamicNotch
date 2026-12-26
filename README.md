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

<img src="assets/screenshots/notch-home.png" width="760" alt="Home with player and lyrics">

</div>

## Features

| | |
| :--- | :--- |
| 🎵 **Now Playing** | Home shows whatever is really playing, browser videos included, with cover, seek bar and output picker. Optional lyrics follow the song beside it, a click on a line jumps there |
| 📅 **Calendar** | Its own tab with an endless day wheel, the events of the day and a one-click **Join** for Zoom, Meet and Teams |
| 🤖 **Agents** | Hand a small task to your own Claude Code or Codex, now or on a schedule, and read the answer in the notch. Or open it in Antigravity or T3 Code |
| ✅ **Reminders** | Overdue and today's reminders. Tick them off, or add one by typing "dentist tomorrow at 9", in English or Hungarian |
| 🎙 **Mute everywhere** | One click during a call mutes every microphone, until the call ends or you unmute. Names a microphone macOS cannot mute |
| 📥 **Shelf** | Opens when you drag a file to the notch. Keep references, preview with Quick Look, drag them out again. Swipe through them when there are many |
| 📡 **AirDrop** | Drop files on the zone to open the native AirDrop sheet |
| ⏱ **Timer** | Presets and scroll wheels for any length, like on the Apple Watch. Rings with a bell and a buzz on your trackpad, for up to a minute |
| 🟢 **Live Activities** | Timer, downloads, meeting countdown, agents and screen recording, in the closed notch and on Home. Camera and microphone are a colored dot |
| 🔊 **System feedback** | Volume and brightness in place of the macOS display, charging and Bluetooth devices |
| ✨ **Siri and Spotlight** | Docks the system panel below the notch, with a colored aura for Siri |
| 🖥 **Every display** | Measures the real notch, or uses your Mac model's size on external monitors. Can also float as an island. Slips away for Mission Control and comes back once the windows are in place |

<div align="center">
<img src="assets/screenshots/notch-shelf.png" width="49%" alt="Shelf"> <img src="assets/screenshots/island-home.png" width="49%" alt="Floating island">
<img src="assets/screenshots/notch-split.png" width="49%" alt="Two activities"> <img src="assets/screenshots/island-siri.png" width="49%" alt="Siri aura">
<img src="assets/screenshots/notch-timer.png" width="49%" alt="Custom timer with scroll wheels"> <img src="assets/screenshots/notch-calendar.png" width="49%" alt="Calendar">
<img src="assets/screenshots/notch-agents.png" width="49%" alt="Agents"> <img src="assets/screenshots/notch-reminders.png" width="49%" alt="Reminders">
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
| Swipe left / right with two fingers | Switch between the tabs |
| Swipe down / up | Open / close. Lists and lyrics scroll instead of closing |
| Swipe over the days in Calendar | Go through the days, without a limit. The arrows jump a week |
| Swipe over the files on the Shelf | Go through them once there are more than four. The arrows turn a whole page |
| Scroll or click the lyrics | Look around, they follow the song again after three seconds. A click jumps to that line |
| Trackpad tap | Felt when the pointer enters the notch, on swipes, over a drop zone and when changing days or going through files. Can be turned off |
| Click a shelf file, or press Space on it | Quick Look |

## Permissions

Everything is optional. Without a permission only that feature is missing.

| Permission | Used for |
| :--- | :--- |
| Calendar | Events and meeting countdown |
| Reminders | The Reminders tab |
| Accessibility | Docking Siri and Spotlight, replacing the macOS volume and brightness display, mirroring menu bar Live Activities |
| Bluetooth | Connection and battery of headphones |
| Downloads folder | Download progress |
| Automation | Control of Music and Spotify while macOS directs media keys elsewhere |

The app itself uses the network only for **Lyrics**, off by default. When on, it sends the title, artist, album and length of songs from music apps to [lrclib.net](https://lrclib.net). Who sings which line comes from the public [AMLL TTML DB](https://github.com/amll-dev/amll-ttml-db) on GitHub: its list of songs is fetched once a week and searched on the Mac, then only the file of a song found there is loaded. Browser titles are never sent. Camera and microphone indicators read only the "in use" flag and never open the device.

## Agents and your accounts

DynamicNotch starts the official command line tools that are installed on your Mac, unmodified and with the sign-in they already have. It never reads, stores or forwards passwords, tokens or API keys. One task is one run: nothing is retried, and each tool runs one task at a time. Each tool only shows up when its app or command line tool is installed, and a program that is not signed by its maker is never started. No agent is preselected. Your plan or API key pays for the runs, and the terms of each provider apply.

A task sees either a folder or the internet, not both, so that a web page cannot talk an agent into sending your files away.

| Tool | Without a folder | With a folder |
| :--- | :--- | :--- |
| Claude Code | Web, no files | Reads the folder, edits only if allowed. No web, no commands |
| Codex | Web search, no files | Reads the folder, edits only if allowed. Commands run in its sandbox without network |
| Antigravity | Opens in the Antigravity app with your text filled in. You press send there | Chosen in the app |
| T3 Code | Opens in T3 Code with your text filled in. You press send there | Chosen in the app |

The limits of Claude Code and Codex were tested offline with versions 2.1.358 and 0.179.0. Claude Code also reaches folders you listed as additional directories in its settings, and Codex always gets your global `AGENTS.md`. Scheduled tasks run while DynamicNotch is open. One that was missed while the Mac slept is made up once.

Antigravity and T3 Code tasks are only opened, never run: DynamicNotch uses their documented `antigravity://open` and `t3code://new` links, and you press send in the app. So nothing runs with your Google account from here. For repeating tasks use the schedules in those apps.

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

- Playback data, brightness, screen recording detection, Mission Control and headphone battery rely on private macOS interfaces. If one changes, that feature turns itself off.
- Mirroring menu bar Live Activities is experimental and off by default.
- macOS accepts media commands for one player at a time. If another app is the one playing, its play button brings that app to the front instead. Music and Spotify are always controlled directly.
- Notch sizes for Macs with a closed lid come from published measurements. The 15-inch Air has none yet and uses the default.
- The microphone of an iPhone cannot be muted by any Mac app. During a mute the notch switches to another microphone where possible and warns if you can still be heard.
- Reminders added in the notch cannot repeat.
- Without Accessibility access macOS shows its own volume and brightness display as well. It also does while the notch is open, for outputs without a volume control, and for brightness when an external display can be adjusted too.

## Credits

[mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) by Jonas van den Berg (BSD 3-Clause) provides playback data. The feature set is inspired by [boring.notch](https://github.com/TheBoredTeam/boring.notch), no code was taken from it.

## License

[MIT](LICENSE)
