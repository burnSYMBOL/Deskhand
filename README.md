# Deskhand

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
| Close and quit buttons in Mission Control | yes | Task View already has them |
| Quit apps when their last window closes | yes | Windows apps already do |
| Block apps from the internet | stays on when Deskhand is closed | Windows Firewall, stays when closed |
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
    Deskhand --live <what> <test app> <log>                # real windows; only starts when the Mac has been idle for a minute
    dotnet windows/tools/Checks/bin/Release/net10.0/Checks.dll <folder>   # logic, clicks and page pictures, off-screen

## What it does while nothing happens

Nothing: there are no routine checks. macOS and Windows say when a program starts, a mouse is plugged in, the permission or a setting changes, or a window may have moved.

- **Blocking on the Mac** sleeps until something connects. The connection watcher reports ordinary sockets, and the kernel's log (`log stream`, `flow_entry_alloc`) names the program behind every connection made with Apple's networking library, about a millisecond after it opens. Deskhand then looks 200 times a second until 0.4 seconds after the last report. If the log can't be read (only administrators may), it keeps looking all the time instead, so blocking never depends on it.
- **While permission is missing** it looks every 2 seconds whether it has been given. That ends for good once it has.
- `--live quietly <test app>` proves that there are no routine checks and that memory doesn't add up; `--live rest <test app> <log>` measures processor use; `--live net <test app> <log> quiet` has a silent app connect now and then while Deskhand sleeps.

The Windows program is neither packed nor compiled at start, which makes the file larger (about 145 MB) and lets it open about twice as fast.

## Limits

- Mac blocking works by cutting an app's connections as they open. `--live net <test app> <log> hammer` proves it against an app that never stops trying: run `netoff` beside it for comparison. It can't stop programs that run as the system, and it may also cut an app's connections to this same Mac.
- Pointer speed on the Mac uses a private macOS call and has not been tried with a real mouse.
- "Names" in the connection list asks your own name server which name belongs to an address. It can be switched off.
- The Windows version has only been checked off-screen on a Mac. Swiping, the shared line, smooth scrolling, the connection list, the text bar and the firewall need a run on a real PC.
