# Deskhand

One small app for windows, scrolling, selected text and internet access. Two native versions: `mac/` (Swift, Apple silicon, macOS 14 or later) and `windows/` (C#, Windows 10 and 11).

| | Mac | Windows |
|---|---|---|
| Swipe a title bar with two fingers: up fills the screen, left or right takes half, down puts it back | yes, the Dock stays visible | yes, up maximizes |
| Keyboard shortcuts for halves, corners and thirds | yes | yes |
| Mouse wheel turns the usual way while the trackpad keeps its own direction | yes | finds and fixes mice set backward |
| Bar next to selected text, with your own buttons | yes | yes |
| Close and quit buttons in Mission Control | yes | Task View already has them |
| Quit apps when their last window closes | yes | Windows apps already do |
| Block apps from the internet | stays on when Deskhand is closed | Windows Firewall, stays when closed |

## Build

    mac/make.sh            # dist/mac: app and .dmg (signed without any name or email; refuses to build otherwise)
    windows/build.sh       # dist/windows: one .exe each for Intel/AMD and Arm PCs, built on a Mac

## Check

    Deskhand.app/Contents/MacOS/Deskhand --checks          # logic
    mac/Tests/guard.sh <Deskhand.app> <test app>           # blocking goes on when Deskhand is closed or crashes
    Deskhand --live <what> <test app> <log>                # real windows; only starts when the Mac has been idle for a minute
    dotnet windows/tools/Checks/bin/Release/net10.0/Checks.dll <folder>   # logic, clicks and page pictures, off-screen

## Limits

- Mac blocking works by cutting an app's connections as they open. `--live net <test app> <log> hammer` proves it against an app that never stops trying: run `netoff` beside it for comparison. It can't stop programs that run as the system, and it may also cut an app's connections to this same Mac.
- The Windows version has only been checked off-screen on a Mac. Swiping, the text bar and the firewall need a run on a real PC.
