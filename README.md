<div align="center">

<img src="docs/banner.svg" alt="Deskhand: one small app instead of a dozen, for Mac and Windows" width="100%">

<br><br>

![macOS](https://img.shields.io/badge/macOS_14+-Apple%20silicon-0B5CFF?style=for-the-badge&logo=apple&logoColor=white)
![Windows](https://img.shields.io/badge/Windows-10%20%7C%2011-3B2FA8?style=for-the-badge)
![No tracking](https://img.shields.io/badge/Tracking-none-1E9E6A?style=for-the-badge)
![MIT license](https://img.shields.io/badge/License-MIT-F5A524?style=for-the-badge)

### [⬇️ Download](../../releases/latest) &nbsp;·&nbsp; [🪟 Windows](#-swipe-windows-into-place) &nbsp;·&nbsp; [✂️ Text bar](#%EF%B8%8F-select-a-word-get-a-bar) &nbsp;·&nbsp; [🌐 Internet](#-decide-who-goes-online) &nbsp;·&nbsp; [❓ Help](#-help)

</div>

<br>

<div align="center">
<img src="docs/tour.webp" alt="Deskhand's pages: a map of what is online, a list of connections, the log, windows, accent colors and keep awake" width="88%">
<br>
<sub>The real app with made-up data.</sub>
</div>

<br>

Deskhand puts the small helpers you'd usually collect one by one into a single app. Switch on what you like and leave the rest off.

<img src="docs/line.svg" alt="" width="100%">

## 🪟 Swipe windows into place

<img src="docs/swipe.svg" alt="Two fingers on a title bar: up fills the screen, down puts it back, left and right take half" width="100%">

- Halves, corners and thirds, by swipe or by keyboard
- Drag the line between two windows to size both at once
- Save a layout of several apps under a name, and bring it all back with one click or shortcut
- Have an app always open in the same place, such as Notes on the right half
- Every shortcut can be changed, and any app can be left alone

<img src="docs/line.svg" alt="" width="100%">

## ✂️ Select a word, get a bar

<img src="docs/text.svg" alt="Select words and a small black bar offers cut, copy, paste, search and translate" width="100%">

Cut, copy, paste, search or translate right where you are. Add buttons of your own, and pick any accent color.

✍️ **Typed “evvvhing”?** Select it and the bar offers **everything**. One click swaps it in. It works offline, and nothing you select leaves your computer.

<img src="docs/line.svg" alt="" width="100%">

## 🌐 Decide who goes online

<img src="docs/ask.svg" alt="A new app tries to go online, is held back, and Deskhand asks whether to allow it" width="100%">

| | |
|:--|:--|
| 🚫 **Cut off** | Block any app from the internet, for good or let it on for a while |
| 🙋 **Ask first** | New apps wait until you say yes (off until you switch it on) |
| 🕵️ **Changed maker** | While Ask first is on, an app that is suddenly signed by someone else, or by nobody, is held back and asked about again |
| 📡 **Live list** | Every connection: which app, where to, and how |
| 📶 **Data** | How much each app downloaded and uploaded, today or in a week or month |
| 📜 **Log** | Who connected where in the past 5 minutes, hour, day, week or month (off until you switch it on) |

The log marks apps that are new, have no known maker, or were reached from outside. That can help you spot something odd, but it can't tell you for certain whether it's a virus. It never leaves your computer.

<img src="docs/line.svg" alt="" width="100%">

## 🧰 And the rest

| | Mac | Windows |
|:--|:-:|:-:|
| 🖱️ Normal wheel direction for a mouse, natural for the trackpad | ✅ | ✅ |
| 🌊 Smooth scrolling | ✅ | ✅ |
| ☕ Keep awake, for as long as you say or while certain apps are open | ✅ | ✅ |
| 📊 What has been using your battery (off until you switch it on) | ✅ | ✅ |
| 🪫 Date, battery or Deskhand's own icon in the menu bar or by the clock: any one, or all three | ✅ | ✅ |
| 🌙 Night light from yellow to red, as strong as you like, at set hours or by shortcut | ✅ | ✅ |
| 🔊 A volume for each app, and outputs that keep their own | ✅ | ✅ |
| 🎥 A note when an app starts using the camera or microphone | ✅ | ✅ |
| 🎧 Batteries of Bluetooth mice, keyboards, headphones and AirPods, as far as they tell your system | ✅ | ✅ |
| 🐷 A note when an app suddenly drains the battery | ✅ | ✅ |
| 🍃 Low Power Mode or energy saver with one click, or by itself at a percentage | ✅ | ✅ |
| ⚡ Startup items, processes and services | ✅ | ✅ |
| 🔔 A note when something new starts by itself, with a button to turn it off | ✅ | ✅ |
| 🔑 Asks Windows for permission only once, if you like | | ✅ |
| 💾 Save and restore every setting | ✅ | ✅ |
| 🔄 Updates itself, but only looks when you click | ✅ | ✅ |
| ❌ Close and quit buttons in Mission Control | ✅ | |
| 🚪 Quit apps when their last window closes | ✅ | |
| 🧹 Uninstall apps with the files they left elsewhere | ✅ | |
| ⬛ Black menu bar that hides the notch | ✅ | |
| 📅 A month calendar behind the icon | ✅ | ✅ |
| ☀️ Extra bright: everything uses the light an XDR screen keeps for HDR video (off until you switch it on) | ✅ | |
| 🔋 Stop charging at 80%, or where you like, and go to 100% just once when you need it | ✅ | |

<img src="docs/line.svg" alt="" width="100%">

## 😴 It sleeps when you don't need it

Most helpers keep looking whether something happened. Deskhand waits until the system tells it.

```mermaid
flowchart LR
    A[😴 Deskhand sleeps] -->|you swipe, select<br>or an app connects| B[⚡ wakes up]
    B --> C[does the one thing]
    C --> A
```

Only the pages that show live lists look regularly, and only while you have them open.

<img src="docs/line.svg" alt="" width="100%">

## 🚀 Get started

| | |
|:--|:--|
| 🍎 **Mac** | Open the `.dmg`, drag Deskhand into Applications, open it and allow **Accessibility** when asked |
| 🪟 **Windows** | Download the `.exe`, open it and click **Install**. It lands in the Start menu, and under Settings → Apps if you want to remove it. `x64` is for most PCs, `arm64` for Snapdragon ones |

## ❓ Help

<details>
<summary><b>My system warns me when I open it</b></summary>
<br>

Deskhand isn't signed with a paid certificate, so that's expected.

**Mac:** try to open it once, then go to System Settings → Privacy & Security and choose **Open Anyway**.
**Windows:** choose **More info**, then **Run anyway**.

</details>

<details>
<summary><b>Why does it need Accessibility on the Mac?</b></summary>
<br>

macOS only lets apps move windows and read selected text with that permission. Without it, blocking and the tools still work.

</details>

<details>
<summary><b>Good to know</b></summary>
<br>

- **Closing the window** doesn't quit Deskhand. It stays in the menu bar or by the clock, where you can quit it too. Windows may keep the icon behind the little arrow: drag it out to always see it. Want it gone with its window instead? **General → Quit when I close this window**.
- **Volume of each app on a Mac:** needs macOS 14.2, which asks for permission the first time you move a slider. Nothing is recorded.
- **Low Power Mode on a Mac:** macOS asks for your password once, because only an administrator may switch it.
- **Bluetooth batteries:** only what a device tells your system. AirPods don't tell Windows.
- **Battery use:** off until you turn it on, so nothing is recorded before. On a Mac it shows each app, the screen, memory, macOS and sleep. Wi-Fi, storage and a few other parts have no meter, so they share one line. On Windows it depends on the PC: with an energy meter for the processor you see where the battery went, but the screen is together with the other parts. Without one it goes by how much work each program did.
- **Charge limit below 80%:** needs a small helper that hasn't been tried on a real Mac. From 80% up, macOS's own limit does the work.
- **Extra bright:** needs an XDR screen, such as in a 14 or 16-inch MacBook Pro with Apple silicon. It was tried on one of those, but not on Apple's separate XDR displays. A white page gets about twice as bright, going by the screen's power use. That also uses more battery.
- **Blocking on the Mac:** can't stop programs that run as the system itself.
- **A set number of connections:** exact on the Mac. A web page often opens more than one, so 6 connections can mean fewer than 6 pages. On Windows the connection that goes over the limit can start before it is cut.
- **Updates:** on a Mac an update must carry the same signature as the app you have. The Windows file has no signature, so there Deskhand compares it with the fingerprint GitHub shows.
- **Updates of blocked apps on Windows:** some apps move to a new folder when they update. Deskhand then blocks the new version too, or asks you first if Windows wants permission. Until then it can get online.
- **Ask first:** on a Mac it needs an administrator account to catch every app. It only holds new apps back while Deskhand is open. An app's first try fails, so it may need a second one. On Windows, asking and the log need permission each time Deskhand starts, unless you turn on **Ask for permission only once**.
- **Several people on one PC:** each person's Deskhand only changes its own blocks, but Windows applies a block to everyone who uses the PC.
- **Changed maker:** compares with the last time Deskhand saw the app, so it can't tell about a change from before. An app can get out for a moment on Windows before it is cut off.
- **Startup notes:** the Mac shows its own note for login items, so Deskhand only tells about background programs. On Windows, scheduled tasks aren't covered.
- **Log:** on a Mac, very short connections can be listed without an address.
- **Permission only once:** Deskhand puts a small helper (about 0.1 MB) in Program Files that Windows starts for you without asking. Windows only asks again if an update changes that helper. Another program running under your name could then use it to change Deskhand's blocks without a question.
- **Reports from Windows:** Windows itself tells Deskhand about connections, the way simplewall does it. Deskhand tests that on your PC first. If it doesn't work there, it has to look regularly instead while a limit or the log is on.

</details>

<details>
<summary><b>How do I remove it?</b></summary>
<br>

**Mac:** switch off **Open when I log in** and **Keep blocking apps when Deskhand is closed**. If you gave your password for a charge limit, click **Remove** on the Battery page. If you use the black menu bar, switch it off and visit each of your desktops once, so each gets its own picture back. Then quit Deskhand and move it to the Trash. Its files are in `~/Library/Application Support/Deskhand`.
**Windows:** let blocked apps back on, switch off **Open when I sign in** and **Ask for permission only once**, then quit it and delete the `.exe` and `%APPDATA%\Deskhand`.

</details>

## 🛠️ Build it

On a Mac with Xcode's tools and the [.NET 10 SDK](https://dotnet.microsoft.com/download):

```bash
mac/make.sh        # the Mac app and .dmg
windows/build.sh   # checks, then both Windows versions
```

More about the code is in [Developing](docs/DEVELOPING.md). The moving pictures are drawn by [art.py](docs/make/art.py).

## 🙏 Thanks

[Avalonia](https://avaloniaui.net/), [SkiaSharp](https://github.com/mono/SkiaSharp) and the [Inter](https://rsms.me/inter/) font. See [the notices](THIRD-PARTY-NOTICES.md).

<div align="center">
<br>
<img src="docs/line.svg" alt="" width="60%">
<br>

**Created by [burnSYMBOL.com](https://burnsymbol.com)**

</div>
