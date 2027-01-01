# Developing Deskhand

One small app for windows, scrolling, selected text and internet access. Two native versions: `mac/` (Swift, Apple silicon, macOS 14 or later) and `windows/` (C#, Windows 10 and 11).

| | Mac | Windows |
|---|---|---|
| Swipe a title bar with two fingers: up fills the screen, left or right takes half, down puts it back | yes, the Dock stays visible | yes, up maximizes |
| Keyboard shortcuts for halves, corners, thirds, fill and almost fill | yes (⌃⌥A almost fills) | yes (Ctrl Alt A almost maximizes) |
| Every shortcut can be changed, cleared or reset, and so can the keys that start them all | yes | yes |
| Any accent color, Electric blue at first; the bar next to selected text follows it | yes | yes |
| Lists of apps where the window features or the text bar stay off | yes | yes |
| Drag the line between neighboring windows to size them together | yes, Option (or another key) sizes just one | yes, Alt (or another key) sizes just one |
| Mouse wheel turns the usual way while the trackpad keeps its own direction | yes | finds and fixes mice set backward |
| Pointer speed | only for mice, put back when Deskhand quits | Windows' own setting |
| Smooth scrolling for wheels that move in steps (off until switched on) | yes | yes |
| Bar next to selected text, with your own buttons | yes | yes |
| Better spellings for one misspelled word, offline | macOS' own checker and `words.txt` | Windows' own checker and `words.txt` |
| Close and quit buttons in Mission Control | yes | Task View already has them |
| Quit apps when their last window closes | yes | Windows apps already do |
| Block apps from the internet | stays on when Deskhand is closed | Windows Firewall, stays when closed |
| Let a blocked app online for a while: minutes, opens or connections | yes, time goes on when Deskhand is closed | yes, ends when Deskhand closes |
| Save every setting in one file, restore it, and undo that | yes | yes |
| Text bar: black glass, the accent color under the cursor | yes | yes |
| Keep awake, with or without an end; it goes on after an update or a restart | yes, with a cup in the menu bar while it does | yes, also in the menu by the clock |
| Keep awake while chosen apps are open | yes | yes |
| Saved window layouts, each with its own shortcut | yes | yes |
| Update from GitHub, only when asked | yes | yes |
| Startup items, processes and services | yes | yes |
| Ask before a new app goes online (off at first) | yes | yes |
| Log of connections, up to 30 days (off at first) | yes | yes |
| Uninstall an app with its files elsewhere | yes | no, Windows has its own |
| Black menu bar that hides the notch, menu bar calendar | yes | no |
| Extra bright: more than normal white on an XDR screen | yes | no, Windows has its own slider while HDR is on |
| What used the battery: apps, screen, memory, the system, sleep | yes, by energy | yes, without the screen; by energy on PCs with a meter, else by processor time |
| Battery and percentage in the menu bar | yes | no, Windows has its own |
| Stop charging at a percentage | yes | no, every maker does it differently |
| Live list of every connection: app, address, port, type, state | also speed and stopped tries | yes |

## Build

    mac/make.sh            # dist/mac: app and .dmg (no person's name or email in the signature; refuses to build otherwise)
    mac/sign-setup.sh      # once: makes the "Deskhand" certificate, so macOS keeps the Accessibility permission between versions
    windows/build.sh       # dist/windows: one .exe each for Intel/AMD and Arm PCs, built on a Mac

## Check

    Deskhand.app/Contents/MacOS/Deskhand --checks          # logic
    mac/Tests/guard.sh <Deskhand.app> <test app>           # blocking goes on when Deskhand is closed or crashes
    Deskhand --live own                                    # Deskhand's own window snaps and its page follows
    Deskhand --live keys                                   # changed shortcuts and apps left alone; moves nothing
    Deskhand --live bright                                 # lights the real screen up for about 20 seconds and puts it back
    Deskhand --live spell <test app> <log>                 # misspelled words really get replaced
    Deskhand --live <what> <test app> <log>                # real windows; only starts when the Mac has been idle for a minute
    dotnet windows/tools/Checks/bin/Release/net10.0/Checks.dll <folder>   # logic, clicks and page pictures, off-screen

## What it does while nothing happens

Nothing: there are no routine checks. macOS and Windows say when a program starts, a mouse is plugged in, the permission or a setting changes, or a window may have moved.

- **Blocking on the Mac** sleeps until something connects. The connection watcher reports ordinary sockets, and the kernel's log (`log stream`, `flow_entry_alloc`) names the program behind every connection made with Apple's networking library, about a millisecond after it opens. Deskhand then looks 200 times a second until 0.4 seconds after the last report. If the log can't be read (only administrators may), it keeps looking all the time instead while something is blocked, so blocking never depends on it. Asking about new apps does: without the log most of them aren't noticed, and the page says so.
- **A blocked app** goes by its place or its bundle ID (`Firewall.named`), so a second copy or a moved one is blocked too.
- **Mouse movement** only reaches Deskhand on the Mac while windows sit side by side or Mission Control is open. Whether any do is looked up once after a click, an app switch or a move (`Seam.any`, `Taps.follow`). Windows hands every movement to anyone who listens for clicks, so there Deskhand returns at once.
- **The settings window** is a second copy of the program, started with `--window`, that talks to the main one over its input and output pipes (`Side`). Closing the window ends that program, so all of its memory is given back. The main program keeps and saves the settings.
- **Spelling** (`Spelling`) is asked once, when one editable word gets selected. The system's checker goes first, in the languages the system is set to. `words.txt`, about 2,500 common English words, helps with typing so tangled that the checker has no idea; it is read for that word and let go. The checker itself stays loaded after its first use, and sleeps.
- **While permission is missing** it looks every 2 seconds whether it has been given. That ends for good once it has.
- `--live quietly <test app>` proves that there are no routine checks and that memory doesn't add up; `--live rest <test app> <log>` measures processor use; `--live net <test app> <log> quiet` has a silent app connect now and then while Deskhand sleeps.

The Windows program is neither packed nor compiled at start, which makes the file larger (about 145 MB) and lets it open about twice as fast.

## A blocked app online for a while

A `Pass` lasts for a time, a number of opens or a number of connections (`Passes`). An open lasts until the app quits. The first connection over the limit blocks the app again and ends its other connections.

- On the Mac connections are counted as they open: one kernel log line for each made with Apple's networking library, and one watcher entry for each ordinary socket. The `uuid` in a watcher report names the program, not the connection, so `dh_watch_connections` numbers the connections itself; UDP sockets only count once they carried data, because programs open some just to find a route. Only administrators get this choice, because only they may read the log. If the log ends, the pass ends.
- With Deskhand closed the background copy goes on with time passes and blocks the others, because nobody counts.
- On Windows the helper with administrator rights puts every block back when Deskhand closes or crashes. It counts too: `Reports` subscribes to the Windows Filtering Platform (`FwpmNetEventSubscribe1`, with allowed connections switched on by keyword 16 and put back afterwards), and `Keeper.Doorman` blocks the app at the first connection over the limit. One connection can be reported several times, so the same ends within a minute count once. UDP counts too (such as QUIC), except for looking up names and finding devices. Opens come from `Win32_ProcessTrace`.
- The helper first connects to itself and waits for the report. Without it (`flows 0`, `Net.NoFlows`) Deskhand looks by itself: about seven times a second for connections, once a second for opens and the log. A single real report later switches back.
- `--live pass <test app> <log> exact|links|minutes|opens` proves it with a real app, and `--live side` uses the settings window the way a person would.

## Tools

- **Black menu bar** (`BlackBar`): a black strip between the wallpaper and the menu bar. macOS picks black or white menu text from the wallpaper file, not from what is behind the bar. Only when the text would be black, the picture is swapped for a copy with a black top, kept in Application Support; switching off or quitting puts the user's own back. macOS only allows that for the desktop on screen, so other desktops follow when they come up, and only while Deskhand runs. One of Deskhand's icons tells the color of the text, and macOS reports when it changes.
- **Extra bright** (`Bright`): one see-through pixel with HDR content, drawn once, makes macOS open the range above white. The screen's color table then lifts every color, at most as far as `maximumExtendedDynamicRangeColorComponentValue` allows. macOS reports every change of that range. The table must have 256 steps: on macOS 26 one with 1024 is cut off at full. A white screen took about 13 W before and 26 W after on a 16-inch M1 Pro, and nothing more above a lift of 1.4, though smaller bright areas have more room. The table goes away with the program. The user's own brightness and whether it follows the room are kept in `brightWas` until they are put back.
- **Battery use** (`BatteryUse`): off by default, and then nothing is read or recorded. On a Mac everything an app starts belongs to one group (a coalition), and macOS adds up the energy of its processor and graphics work, also for its own programs and for ones that have ended. Anybody may read that with `coalition_info_resource_usage`. The chip's own meters come from IOReport's "Energy Model" (`dh_chip`): what they count beyond the groups is the core of macOS. The light of the screen is the power meter `PDBR`, read together with the rest and when the screen goes off or on, and averaged over the time between. While asleep counts what the battery held before and after. What the whole Mac used comes from `AccumulatedSystemLoad` in the battery's `PowerTelemetryData`; what is left of it is "Wi-Fi, storage and other parts", for which there are no meters. The percentage is not used for that, because it moves in jumps (1% in 19 seconds was seen at 15 W): what is gone from the battery is shared out by what each part really used. All of it is private to macOS, so a part that can't be read simply ends up in that last line. It is read when macOS reports a new percentage or a change of power source, about 5 ms each time, and only on battery. The differences go to `battery-use.log` next to the settings; its lines add up to the whole. `Deskhand --live use` compares them with the Mac's meters. On Windows, `Meter` reads the Energy Meter Interface (processor, graphics inside it, memory) where the PC has one that ordinary programs may open, (the percentage is all there is for the whole PC, so its jumps end up in the last line and even out over time) and shares the processor's part out by processor time from `NtQuerySystemInformation`. Other PCs only get the processor time. PCs with Modern Standby may not report sleep, which then ends up in the last line. It is woken by `PowerSettingRegisterNotification`. The list "Right now" reads every 3 seconds, only while it is on screen.
- **Charge limit** (`Charge`, `Limit.m`, `Sources/Power`): from 80 percent up macOS's own limit (26.4 and later) is used. It needs no password and works while the Mac sleeps. Below that, or on an older macOS, a small root helper works the chip's switch (`CHTE`, or `CH0B` and `CH0C`). It is only installed when the user asks, sleeps until macOS reports a battery change, takes nothing but a number from 20 to 100, and only from the person at the screen. Macs with firmware from macOS 26.7 or 27 no longer have that switch.
- **Night light** (`Night`): on the Mac it goes into the screen's color table, shared with Extra bright; on Windows `MagSetFullscreenColorEffect` has the compositor do it. Set once, then nothing runs. With set hours there is one timer, for the next change.
- **Sound** (`Sound`): macOS has no volume for each app, so an app below 100 percent is tapped (`AudioHardwareCreateProcessTap`), muted, and played again at its volume; an app at 100 percent is left alone. Windows has a mixer, and Deskhand only works its controls. The default output is set with `IPolicyConfig`, which Microsoft doesn't document.
- **Camera and microphone** (`Spy`): CoreMediaIO and Core Audio listeners on the Mac, where the app behind the camera is read once from the line Control Center logs; on Windows a registry notice on `CapabilityAccessManager\ConsentStore`.
- **Data of each app** (`DataUse`): on the Mac NetworkStatistics gives the sums as connections change and end, only while switched on. Windows counts by itself (`GetAttributedNetworkUsageAsync`), so there it is only asked while the page is open.
- **Battery hog** (`Hog`): compares the last quarter of an hour with what the app usually took, each time Battery use writes a line. Nothing else is measured.
- **Energy saver** (`LowPower`, `Saver`): the root helper runs `pmset` on the Mac. On Windows only the threshold `ESBATTTHRESHOLD` is set, 100 for "now"; the user's own number is kept and put back.
- **Bluetooth batteries** (`Bluetooth`, `Gadgets`): read when a menu or page shows them, never in between.
- **The icon** (`MenuButton`, `Faces`): one button with up to three faces on the Mac. Windows gives each picture 16 pixels, so there each face is its own icon with the same menu, filled at the moment it opens.
- **Installing on Windows** (`Install.cs`): Deskhand copies itself to `%LOCALAPPDATA%\Programs\Deskhand`, with a Start menu link and an entry under Apps, all without an administrator, so updates can go on replacing the file. `--uninstall` puts back what was changed in Windows (blocks, service, energy saver, start with Windows) and then removes it. A newer download that is opened asks the running one to end (`Deskhand.Leave`).
- `--live comfort` tries the night light, data, sound and camera watch on a real Mac.
- **Uninstall**: matches by bundle ID at a dot, so `com.maker.app` never takes files of `com.maker.apps`. Things that only share the name are shown but not ticked. Everything goes to the Trash and can be put back. `Uninstall.allowed` is the last word on what may be moved.
- **Startup**: on the Mac `launchctl disable` and `enable`, on Windows the same marks Task Manager uses, so files and entries stay. Parts of macOS and Windows can't be changed. Processes are read every 3 seconds, only while that page is open.
- **Startup news** (`StartNews`): FSEvents on the three launchd folders on the Mac, `RegNotifyChangeKeyValue` on the Run keys and the list of services plus the two Startup folders on Windows. Nothing runs in between. Numbers in names and paths don't count, so updates are no news. `--live news` tries it with a harmless startup item.
- **Apps with a place** (`Homes`): only listed apps get a watcher on the Mac, and only while they run. On Windows the existing report about the window in front is used. Only an app's first window is placed. `--live homes <test app> <log>` tries it.
- **100% just once** (`Charge.Full`): waits for the charger if needed and ends at 100 percent or when unplugged. `--live full` charges for a moment past the limit and puts it back; macOS takes up to a minute to begin.
- `--live menu <folder>` opens Deskhand's menu and turns a page of the calendar in it.
- `--live bar <folder>` tries the bar, calendar and cup in the real menu bar, `--live job` turns a real startup item off and on (macOS shows a note).

- **Layouts** (`Layouts`): a window is saved as fractions of its screen beside the Dock or taskbar, with the title only when the app has several windows. Putting a layout back opens closed apps and waits for their windows, at most 20 seconds; nothing runs at other times. Apps from the Microsoft Store that share `ApplicationFrameHost.exe` are placed when open, but can't be opened. `--live layout <test app> <log>` tries it, and keeping awake while an app is open.
- **Apps that move with every update** on Windows, such as Discord or those from the Store: `AppRef.Is` takes the same file name in the same app (`Programs.Key`) as the same app. `Net.Watch` has Windows report new programs in the folders of blocked apps, and `Net.Renew` blocks them too. Folders of Store apps can't be watched, so those are noticed when their window comes to the front or Deskhand starts.
- **Firewall rules on Windows** end with a mark of the person (`u-` and six digits made from their SID), so two people on one PC don't remove each other's.
- **After sleep** (`Woke`): Windows' timers don't count time asleep, so one report from Windows makes Deskhand look at end times again.
- **Awake while apps are open** (`Awake`): macOS reports every app that opens or quits. On Windows an app is noticed when a window comes to the front, and Windows reports its end.
- **Updates** (`Updater`): asks GitHub for the latest release, only after a click and only in the window's own program. The file must come from this repository and match GitHub's SHA-256. On a Mac the app inside must also fulfill the installed one's designated requirement, so only builds signed with the same certificate can replace it; copies signed ad hoc never update themselves. The old app goes to the Trash. On Windows the running program is renamed, replaced and deleted at the next start. `--live update <dmg> <copy of an older app>` tries it on a copy. Releases need files named `Deskhand-<version>-mac-apple-silicon.dmg`, `-windows-x64.exe` and `-windows-arm64.exe` and a tag `v<version>`.

## New apps and the log

- **Ask first on the Mac** (`Ask.swift`, `Firewall.fresh`): a program nobody has answered for is cut off at its first report, which can be as early as its first address lookup, and stays off until there is an answer. What is on the Mac when the mode is switched on counts as answered for. Parts of macOS, and what is typed in Terminal, are never asked about. New programs are only held back while Deskhand runs.
- **Ask first on Windows** (`Ask.cs`, `Keeper.Doorman`): the helper hears from Windows when a program starts and blocks a new one in Windows Firewall at once, without a word. The question comes when Windows reports that it tried to connect, as in simplewall. One whose start was missed is held at its first connection. Windows wants its permission each time Deskhand starts. Rules that only wait for an answer go away when Deskhand closes.
- **Log on the Mac** (`Journal.swift`): nothing runs until macOS reports a connection; then `nettop` is read once, at most every two seconds. A connection that is over by then is noted without its address.
- **Permission only once** (`Once.cs`, `Shared/HelperService.cs`, `Helper/`): the helper can be a service (`DeskhandHelper`, started on demand, ends with Deskhand) that only the person who asked may start (`LCRPRC` in its rights). A task that starts Deskhand's own file with the highest rights would be simpler, but that file can be anywhere, so other programs could borrow the rights. The service is a program of its own in Program Files, about 0.1 MB: it uses the .NET Framework 4.8 that is part of Windows and unpacks nothing. It takes only a pipe name of the right form, doesn't let the other end borrow its identity, and only makes firewall rules with Deskhand's name, never against Defender or `svchost`. It is embedded in Deskhand.exe, and one that isn't the same byte for byte isn't started: Windows asks, and it is replaced. So `Helper.csproj` has a fixed version and path map; its bytes only change with the code in `Shared` and `Helper`. If the service doesn't answer within 15 seconds, Deskhand asks for permission as before.
- `windows/Shared` is built into both programs, so only what .NET 10 and .NET Framework 4.8 both know may be used there. The two talk in lines made by `Pack`, not JSON.
- **Changed maker** (`Makers.swift`, `Makers.cs`): the team that signed an app is remembered when it may go online. A signature is only read again when the file's stamp (size, inode or change time) differs. On the Mac the app's connections are cut while that happens. On Windows the helper only reports the changed file; reading it is left to the program without administrator rights. An app found without a signature is read a second time after 1.5 seconds, because it may be in the middle of an update. `--live maker <test app> <log>` tries it.
- **Log on Windows** (`Journal.cs`): the helper passes on every connection Windows reports, so it needs administrator rights as well. Stopped tries don't show.
- The log is one file next to the settings, only on this computer, kept for 30 days or 20 MB. Saved settings hold neither the log nor the list of programs.
- `--live ask <app> <log>` tries it with a never-seen app and a loose program (`Tests/loose.c`, built as `Loose` next to the test app).

- Pressing keys for the user on the Mac: the release must be sent without the special key marked, or macOS believes it is held from then on (`--live text` and `keys` look for that).

## Limits

- The helper for limits below 80 percent has not run yet: it needs an administrator password. Its rule is checked, and reading the switch works.
- The wallpaper swap has only been checked on pictures, because the Mac used for testing already had white menu text.

- Mac blocking works by cutting an app's connections as they open. `--live net <test app> <log> hammer` proves it against an app that never stops trying: run `netoff` beside it for comparison. It can't stop programs that run as the system, and it may also cut an app's connections to this same Mac.
- Pointer speed on the Mac uses a private macOS call and has not been tried with a real mouse.
- "Names" in the connection list asks your own name server which name belongs to an address. It can be switched off.
- The Windows version is built on a Mac, where its checks run off-screen.
