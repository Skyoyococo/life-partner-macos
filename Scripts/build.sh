#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
binary="$(swift build -c release --show-bin-path)/LifePartner"
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
output="${LIFEPARTNER_OUTPUT:-$PWD/dist/$version}"
mkdir -p "$output"
output="$(cd "$output" && pwd)"
dest="$output/Life Partner.app"
if [[ -e "$dest" || -L "$dest" ]]; then
    [[ ! -L "$dest" && "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$dest/Contents/Info.plist")" = local.wkbuddy.mac ]] || {
        echo 'Refusing to replace an unrelated application or link.' >&2; exit 1;
    }
    if ps -axo comm= | grep -Fx "$dest/Contents/MacOS/Life Partner" >/dev/null; then
        echo 'Build to another directory using LIFEPARTNER_OUTPUT. This app is running.' >&2; exit 1
    fi
fi
stage="$(mktemp -d "$output/.build-partner.XXXXXXXX")"
cleanup() {
    if [[ -d "$stage/previous.app" && ! -e "$dest" ]]; then
        mv "$stage/previous.app" "$dest" || { echo "Previous copy at $stage/previous.app" >&2; return 1; }
    fi
    rm -rf "$stage"
}
trap cleanup EXIT
app="$stage/Life Partner.app"
icons="$stage/AppIcon.iconset"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$icons"
install -m 755 "$binary" "$app/Contents/MacOS/Life Partner"
# Leave the SwiftPM product and dSYM intact for diagnostics. Discard only
# local and debug symbols from the distribution copy before signing it.
if codesign -d "$app/Contents/MacOS/Life Partner" 2>/dev/null; then
    codesign --remove-signature "$app/Contents/MacOS/Life Partner"
fi
xcrun strip -S -x "$app/Contents/MacOS/Life Partner"
mkdir -p "$app/Contents/Resources/Phone"
cp Resources/Phone/{index.html,pad.css,pad.js,cipher.js,LICENSE.txt} "$app/Contents/Resources/Phone/"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/Brand/{Qing,WelcomeQing}.png "$app/Contents/Resources/"
cp LICENSE "$app/Contents/Resources/LICENSE"
cp PRIVACY.md PRIVACY.en.md Docs/Tools-4.2.md "$app/Contents/Resources/"
for pack in Ember LittleQing; do
    mkdir -p "$app/Contents/Resources/Pets/$pack"
    cp Resources/Pets/"$pack"/{pet.png,pet.json} "$app/Contents/Resources/Pets/$pack/"
done
cp Resources/Pets/制作要求.txt "$app/Contents/Resources/Pets/"
cp Resources/Pets/制作要求.txt "$stage/AI-prompt.txt"
(cd "$stage" && /usr/bin/zip -q -X Ember.zip AI-prompt.txt)
(cd Resources/Pets && /usr/bin/zip -q -X "$stage/Ember.zip" Ember/pet.json Ember/pet.png)
(cd Resources/Pets/LittleQing && /usr/bin/zip -q -X "$stage/LittleQing.zip" pet.json pet.png)
"$binary" --make-icon "$icons"
iconutil -c icns "$icons" -o "$app/Contents/Resources/AppIcon.icns"
widget="$app/Contents/PlugIns/TodayWidget.appex"
mkdir -p "$widget/Contents/MacOS" "$widget/Contents/Resources"
cp Widget/Info.plist "$widget/Contents/Info.plist"
"$binary" --widget-artwork "$widget/Contents/Resources"
xcrun swiftc -parse-as-library -O -application-extension -target "$(uname -m)-apple-macosx14.0" \
    -Xlinker -e -Xlinker _NSExtensionMain \
    Sources/BuddyCore/TodaySnapshot.swift Sources/BuddyCore/ToolboxSnapshot.swift Widget/TodayWidget.swift Widget/ToolboxWidget.swift -o "$widget/Contents/MacOS/TodayWidget"
identity="${LIFEPARTNER_SIGN_IDENTITY:--}"
flags=(--force --sign "$identity")
if [[ "$identity" != "-" ]]; then flags+=(--options runtime --timestamp); fi
codesign "${flags[@]}" --entitlements Widget/TodayWidget.entitlements "$widget"
xcrun swiftc -parse-as-library -O -target "$(uname -m)-apple-macosx14.0" \
    Sources/BuddyCore/Duty.swift Sources/BuddyCore/Quota.swift Scripts/PartnerSignal.swift -o "$app/Contents/MacOS/PartnerSignal"
codesign "${flags[@]}" "$app/Contents/MacOS/PartnerSignal"
codesign "${flags[@]}" "$app"
codesign --verify --strict --deep "$app"
if [[ -e "$dest" ]]; then mv "$dest" "$stage/previous.app"; fi
mv "$app" "$dest"
mv "$stage/Ember.zip" "$stage/LittleQing.zip" "$output/"
echo "$dest"
