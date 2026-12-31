#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release -Xswiftc -DLIFEPARTNER_PROFILE
app="$PWD/.build/Measure.app"
mkdir -p "$app/Contents/MacOS"
install -m 755 "$(swift build -c release --show-bin-path)/LifePartner" "$app/Contents/MacOS/Life Partner"
cp Resources/Info.plist "$app/Contents/"
mkdir -p "$app/Contents/Resources"
cp -R Resources/Pets "$app/Contents/Resources/"
cp Resources/Brand/{Qing,WelcomeQing}.png "$app/Contents/Resources/"
plutil -replace CFBundleIdentifier -string local.wkbuddy.measure "$app/Contents/Info.plist"
codesign --force --sign - "$app"
if [[ $# == 0 ]]; then
    "$app/Contents/MacOS/Life Partner"
else
    for stage in "$@"; do
        LIFEPARTNER_COLD="$stage" "$app/Contents/MacOS/Life Partner"
    done
fi
