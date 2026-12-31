#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
stage="$PWD/.build/WidgetCheck"
mkdir -p "$stage"
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
output="${LIFEPARTNER_OUTPUT:-$PWD/dist/$version}"
cp "$output/Life Partner.app/Contents/PlugIns/TodayWidget.appex/Contents/Resources/"*.png "$stage/"
xcrun swiftc -parse-as-library -D WIDGET_CHECK Sources/BuddyCore/TodaySnapshot.swift Sources/BuddyCore/ToolboxSnapshot.swift Widget/TodayWidget.swift Widget/ToolboxWidget.swift -o "$stage/Check"
"$stage/Check" "$stage"
if [[ "${1:-}" = "--verify-summary" ]]; then
    app="$stage/Check.app"
    mkdir -p "$app/Contents/MacOS"
    install -m 755 "$stage/Check" "$app/Contents/MacOS/Check"
    plutil -create xml1 "$app/Contents/Info.plist"
    plutil -insert CFBundleIdentifier -string local.wkbuddy.mac.WidgetCheck "$app/Contents/Info.plist"
    plutil -insert CFBundleExecutable -string Check "$app/Contents/Info.plist"
    plutil -insert CFBundlePackageType -string APPL "$app/Contents/Info.plist"
    codesign --force -s - --entitlements Widget/TodayWidget.entitlements "$app"
    "$app/Contents/MacOS/Check"
fi
