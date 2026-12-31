#!/bin/bash
# Build a second, temporary app from the same release binary. No registered services,
# URL handlers, widget, event helper, shared records, login item or hotkeys.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
cd "$(dirname "$0")/.."
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
output="${LIFEPARTNER_OUTPUT:-$PWD/dist/$version}"
output="$(cd "$output" && pwd -P)"
source_app="$output/Life Partner.app"
name='Life Partner 预览.app'
id=local.wkbuddy.preview41
binary='Life Partner Preview'
dest="$output/$name"
read_key() { /usr/libexec/PlistBuddy -c "Print :$2" "$1/Contents/Info.plist"; }
[[ "$(read_key "$source_app" CFBundleIdentifier)" == local.wkbuddy.mac ]]
[[ "$(read_key "$source_app" CFBundleShortVersionString)" == "$version" ]]
codesign --verify --strict --deep "$source_app"
if [[ -e "$dest" || -L "$dest" ]]; then
    [[ ! -L "$dest" && "$(read_key "$dest" CFBundleIdentifier)" == "$id" ]] || exit 1
    if ps -axo comm= | grep -Fx "$dest/Contents/MacOS/$binary" >/dev/null; then
        echo "请先退出旧的临时预览。" >&2; exit 1
    fi
fi
temp="$(mktemp -d "$output/.life-preview.XXXXXXXX")"
cleanup() {
    if [[ -d "$temp/previous.app" && ! -e "$dest" ]]; then
        mv "$temp/previous.app" "$dest" || { echo "Previous preview at $temp/previous.app" >&2; return 1; }
    fi
    rm -rf "$temp"
}
trap cleanup EXIT
app="$temp/$name"
mkdir -p "$app/Contents/MacOS"
cp -R "$source_app/Contents/Resources" "$app/Contents/"
install -m 755 "$source_app/Contents/MacOS/Life Partner" "$app/Contents/MacOS/$binary"
plist="$app/Contents/Info.plist"
cp "$source_app/Contents/Info.plist" "$plist"
plutil -remove CFBundleURLTypes "$plist"
plutil -remove NSServices "$plist"
plutil -replace CFBundleIdentifier -string "$id" "$plist"
plutil -replace CFBundleExecutable -string "$binary" "$plist"
plutil -replace CFBundleName -string "$binary" "$plist"
plutil -replace CFBundleDisplayName -string 'Life Partner 预览' "$plist"
codesign --force --sign - "$app"
codesign --verify --strict --deep "$app"
[[ "$(read_key "$app" CFBundleIdentifier)" == "$id" ]]
if [[ -d "$dest" ]]; then mv "$dest" "$temp/previous.app"; fi
mv "$app" "$dest"
echo "$dest"
