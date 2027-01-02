#!/bin/bash
# Runs the checks, then builds one self-contained .exe for each kind of PC into ../dist/windows.
set -euo pipefail
cd "$(dirname "$0")"
V=$(cat ../VERSION); OUT=../dist/windows; W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
dotnet build Helper -c Release -nologo -v q # the small helper travels inside Deskhand
dotnet build tools/Checks -c Release -nologo -v q
dotnet tools/Checks/bin/Release/net10.0/Checks.dll "$W/shots"
# The icon by the clock has to be really put up: made alone isn't enough, Windows would show nothing.
mkdir "$W/home"; I=$(HOME="$W/home" DOTNET_NOLOGO=1 tools/Checks/bin/Release/net10.0/Checks live-icon 2>/dev/null | grep made || true); echo "Icon by the clock: $I"; [ "$I" = "made 1, up 1" ]
mkdir -p "$OUT"
for r in win-x64 win-arm64; do
  dotnet publish Deskhand -c Release -r $r --self-contained true -nologo -v q -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:EnableCompressionInSingleFile=false -p:PublishReadyToRun=true -p:DebugType=none -o "$W/$r"
  cp "$W/$r/Deskhand.exe" "$OUT/Deskhand-$V-windows-${r#win-}.exe"
done
ls -lh "$OUT"
