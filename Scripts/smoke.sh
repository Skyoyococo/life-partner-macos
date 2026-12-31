#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build
export LIFEPARTNER_SMOKE_DIR="$PWD/.build/smoke"
if [[ "${LP_OFFSCREEN:-0}" == 1 ]]; then
    export LIFEPARTNER_SMOKE_DIR="$PWD/.build/offscreen"
fi
mkdir -p "$LIFEPARTNER_SMOKE_DIR"
binary="$(swift build --show-bin-path)/LifePartner"
if [[ "${LIFEPARTNER_CHECK_GUARD:-}" != 1 && "${LIFEPARTNER_FOCUS_ONLY:-}" != 1 ]]; then
    exec "$binary"
fi

# LaunchServices gives the two-process focus check a real foreground app on macOS.
app="$PWD/.build/GuardFocus.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m755 "$binary" "$app/Contents/MacOS/GuardFocus"
cp -R Resources/Pets "$app/Contents/Resources/"
cp Resources/Brand/Qing.png "$app/Contents/Resources/"
plist="$app/Contents/Info.plist"
plutil -create xml1 "$plist"
plutil -insert CFBundleExecutable -string GuardFocus "$plist"
plutil -insert CFBundleIdentifier -string local.wkbuddy.guardfocus "$plist"
plutil -insert CFBundlePackageType -string APPL "$plist"
plutil -insert CFBundleName -string GuardFocus "$plist"
codesign --force -s - "$app"
run_bundled_smoke() {
    local focus="$1"
    local out="$PWD/.build/guard-app-$focus.log"
    : > "$out"
    open -W -n --env LIFEPARTNER_SMOKE_DIR="$LIFEPARTNER_SMOKE_DIR" \
        --env LIFEPARTNER_FOCUS_ONLY="$focus" --env NSUnbufferedIO=YES \
        --stdout "$out" --stderr "$out" "$app"
    cat "$out"
    grep -q "$2" "$out"
}
# A new foreground launch is needed for the two-process check. The normal suite
# intentionally ends in accessory mode after closing the statistics window.
if [[ "${LIFEPARTNER_FOCUS_ONLY:-}" != 1 ]]; then
    run_bundled_smoke 0 '^PASS$'
fi
run_bundled_smoke 1 '^PASS foreground app'
