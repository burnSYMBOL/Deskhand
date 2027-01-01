#!/bin/bash
# Builds Deskhand.app and a .dmg for Apple silicon into ../dist/mac.
# Signed with a certificate made on this Mac by sign-setup.sh. Its only name is "Deskhand": no person, no email.
# As it stays the same, macOS keeps the Accessibility permission from one version to the next.
# Without it the app is signed ad hoc, and macOS asks for the permission again after each update.
# SIGN="Developer ID Application: ..." uses another certificate; one with an email address in it is refused.
set -euo pipefail
cd "$(dirname "$0")"
V=$(cat ../VERSION); OUT=../dist/mac; APP=$OUT/Deskhand.app; W=$(mktemp -d); LIST=(); done_() { rm -rf "$W"; [ ${#LIST[@]} -eq 0 ] || security list-keychains -d user -s "${LIST[@]}"; }; trap done_ EXIT
swift build -c release --arch arm64 2>&1 | grep -E "error|Compiling|Build" | tail -3
rm -rf "$OUT"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$W/i.iconset"
cp "$(swift build -c release --arch arm64 --show-bin-path)/Deskhand" "$APP/Contents/MacOS/"
strip -x "$APP/Contents/MacOS/Deskhand"
mkdir "$APP/Contents/Helpers"; cp "$(swift build -c release --arch arm64 --show-bin-path)/Power" "$APP/Contents/Helpers/deskhand-power"; strip -x "$APP/Contents/Helpers/deskhand-power"
cp ../words.txt "$APP/Contents/Resources/"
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
<key>NSAudioCaptureUsageDescription</key><string>Deskhand plays an app's sound at the volume you chose for it. Nothing is recorded.</string>
</dict></plist>
P
plutil -lint "$APP/Contents/Info.plist" >/dev/null
xattr -cr "$APP"
K="$HOME/Library/Application Support/Deskhand Signing"; KEY=()
if [ -z "${SIGN:-}" ] && [ -f "$K/deskhand.keychain-db" ]; then
  security unlock-keychain -p "$(cat "$K/key")" "$K/deskhand.keychain-db"
  # codesign only looks in listed keychains: list ours while signing, then put the list back.
  while IFS= read -r l; do l="${l#*\"}"; LIST+=("${l%\"*}"); done < <(security list-keychains -d user)
  security list-keychains -d user -s "${LIST[@]}" "$K/deskhand.keychain-db"
  SIGN=$(cat "$K/id"); KEY=(--keychain "$K/deskhand.keychain-db")
fi
codesign --force --options runtime --timestamp=none ${KEY[@]+"${KEY[@]}"} --sign "${SIGN:--}" --identifier com.deskhand.power "$APP/Contents/Helpers/deskhand-power"
# Passing on another app's sound counts as sound input for the hardened runtime.
echo '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>com.apple.security.device.audio-input</key><true/></dict></plist>' > "$W/e.plist"
codesign --force --options runtime --timestamp=none --entitlements "$W/e.plist" ${KEY[@]+"${KEY[@]}"} --sign "${SIGN:--}" "$APP"
codesign --verify --strict "$APP"
# An Apple Development certificate carries the owner's Apple ID email: never let that out.
if codesign -dvvv "$APP" 2>&1 | grep -q '@' || LC_ALL=C grep -aqE 'Apple Development|@(gmail|icloud|me|outlook)\.com' "$APP/Contents/MacOS/Deskhand"; then echo "STOPPED: an email address is in the signature"; rm -rf "$APP"; exit 1; fi
mkdir "$W/dmg"; ditto "$APP" "$W/dmg/Deskhand.app"; ln -s /Applications "$W/dmg/Applications"
hdiutil create -quiet -volname "Deskhand $V" -srcfolder "$W/dmg" -fs HFS+ -format UDZO -ov "$OUT/Deskhand-$V-mac-apple-silicon.dmg"
ls -lh "$OUT"
