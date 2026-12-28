#!/bin/bash
# Builds Deskhand.app and a .dmg for Apple silicon into ../dist/mac.
# Signed without any name or email in it. macOS then asks for the Accessibility permission again after each update.
# SIGN="Developer ID Application: ..." uses a certificate instead; one with an email address in it is refused.
set -euo pipefail
cd "$(dirname "$0")"
V=$(cat ../VERSION); OUT=../dist/mac; APP=$OUT/Deskhand.app; W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
swift build -c release --arch arm64 2>&1 | grep -E "error|Compiling|Build" | tail -3
rm -rf "$OUT"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$W/i.iconset"
cp "$(swift build -c release --arch arm64 --show-bin-path)/Deskhand" "$APP/Contents/MacOS/"
strip -x "$APP/Contents/MacOS/Deskhand"
swift Tests/Icon.swift "$W/i.png"
for s in 16 32 128 256 512; do
  sips -z $s $s "$W/i.png" --out "$W/i.iconset/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$W/i.png" --out "$W/i.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$W/i.iconset" -o "$APP/Contents/Resources/Deskhand.icns"
cat > "$APP/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Deskhand</string>
<key>CFBundleIconFile</key><string>Deskhand</string>
<key>CFBundleIdentifier</key><string>com.deskhand.Deskhand</string>
<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
<key>CFBundleName</key><string>Deskhand</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$V</string>
<key>CFBundleVersion</key><string>$V</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
P
plutil -lint "$APP/Contents/Info.plist" >/dev/null
xattr -cr "$APP"
codesign --force --options runtime --timestamp=none --sign "${SIGN:--}" "$APP"
codesign --verify --strict "$APP"
# An Apple Development certificate carries the owner's Apple ID email: never let that out.
if codesign -dvvv "$APP" 2>&1 | grep -q '@' || LC_ALL=C grep -aqE 'Apple Development|@(gmail|icloud|me|outlook)\.com' "$APP/Contents/MacOS/Deskhand"; then echo "STOPPED: an email address is in the signature"; rm -rf "$APP"; exit 1; fi
mkdir "$W/dmg"; ditto "$APP" "$W/dmg/Deskhand.app"; ln -s /Applications "$W/dmg/Applications"
hdiutil create -quiet -volname "Deskhand $V" -srcfolder "$W/dmg" -fs HFS+ -format UDZO -ov "$OUT/Deskhand-$V-mac-apple-silicon.dmg"
ls -lh "$OUT"
