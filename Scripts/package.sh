#!/bin/bash
# Package a verified build separately so an active app never changes on disk.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
cd "$(dirname "$0")/.."
expected="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
output="${LIFEPARTNER_OUTPUT:-$PWD/dist/$expected}"
output="$(cd "$output" && pwd -P)"
app="$output/Life Partner.app"
key() { /usr/libexec/PlistBuddy -c "Print :$2" "$1/Contents/Info.plist"; }
version="$(key "$app" CFBundleShortVersionString)"
build="$(key "$app" CFBundleVersion)"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$build" =~ ^[0-9]+$ ]]
[[ "$(key "$app" CFBundleIdentifier)" == local.wkbuddy.mac && "$expected" == "$version" ]]
[[ "$build" == "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' Resources/Info.plist)" ]]
widget="$app/Contents/PlugIns/TodayWidget.appex"
[[ "$(key "$widget" CFBundleShortVersionString)" == "$version" && "$(key "$widget" CFBundleVersion)" == "$build" ]]
codesign --verify --strict --deep "$app"
codesign --verify --strict "$app/Contents/MacOS/PartnerSignal"
stage="$(mktemp -d "$output/.life-package.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
archive="Life Partner $version.zip"
updater="更新到 Life Partner $version.command"
ditto -c -k --keepParent "$app" "$stage/$archive"
# Reuse the existing local updater and embed the version taken from the signed app.
sed -e "s/@VERSION@/$version/" -e "s/@BUILD@/$build/" Scripts/update.command.in > "$stage/$updater"
chmod 755 "$stage/$updater"
(
    cd "$stage"
    shasum -a 256 "$archive" > "$archive.sha256"
    "./$updater" --verify
)
for file in "$archive" "$archive.sha256" "$updater"; do mv "$stage/$file" "$output/$file"; done
echo "$output/$archive"
