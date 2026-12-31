#!/bin/bash
# Verify only freshly assembled local artifacts. Never launch the production bundle.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
cd "$(dirname "$0")/.."
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' Resources/Info.plist)"
output="${LIFEPARTNER_OUTPUT:-$PWD/dist/$version}"
output="$(cd "$output" && pwd -P)"
app="$output/Life Partner.app"
preview="$output/Life Partner 预览.app"
widget="$app/Contents/PlugIns/TodayWidget.appex"
key() { /usr/libexec/PlistBuddy -c "Print :$2" "$1/Contents/Info.plist"; }
verify_bundle() {
    local bundle="$1" id="$2"
    [[ ! -L "$bundle" && "$(key "$bundle" CFBundleIdentifier)" == "$id" ]]
    [[ "$(key "$bundle" CFBundleVersion)" == "$build" && "$(key "$bundle" CFBundleShortVersionString)" == "$version" ]]
    [[ -x "$bundle/Contents/MacOS/$(key "$bundle" CFBundleExecutable)" ]]
    codesign --verify --strict --deep "$bundle"
}
verify_bundle "$app" local.wkbuddy.mac
verify_bundle "$preview" local.wkbuddy.preview43
verify_bundle "$widget" local.wkbuddy.mac.TodayWidget
[[ ! -e "$preview/Contents/PlugIns" && ! -e "$preview/Contents/MacOS/PartnerSignal" ]]
for keyname in CFBundleURLTypes NSServices; do
    if key "$preview" "$keyname" >/dev/null 2>&1; then echo "Unexpected preview handler $keyname"; exit 1; fi
done
for bundle in "$app" "$preview"; do
    r="$bundle/Contents/Resources"
    cmp LICENSE "$r/LICENSE"
    cmp PRIVACY.md "$r/PRIVACY.md"
    cmp PRIVACY.en.md "$r/PRIVACY.en.md"
    cmp Docs/Tools-4.3.md "$r/Tools-4.3.md"
    cmp Resources/Phone/LICENSE.txt "$r/Phone/LICENSE.txt"
    cmp Resources/Phone/cipher.js "$r/Phone/cipher.js"
    cmp Resources/Brand/Qing.png "$r/Qing.png"
    cmp Resources/Brand/WelcomeQing.png "$r/WelcomeQing.png"
    [[ -s "$r/AppIcon.icns" && -s "$r/Pets/LittleQing/pet.png" && -s "$r/Pets/Ember/pet.png" ]]
    [[ ! -s "$r/QingIcon.png" ]]
    if find "$bundle" \( -type l -o -name '*.sqlite*' -o -name '*.log' -o -name '.DS_Store' -o -name '*.p12' \) -print | grep -q .; then
        echo 'Unexpected bundled file' >&2; exit 1
    fi
done
# Swift's unstripped link map can include absolute paths even for clean source.
/usr/bin/python3 -B - "$app" "$preview" <<'PY'
from pathlib import Path
import runpy
import sys

private = runpy.run_path("Scripts/source.py")["PRIVATE"]
for bundle in map(Path, sys.argv[1:]):
    for item in bundle.rglob("*"):
        if item.is_symlink() or (item.is_file() and private.search(item.read_bytes())):
            sys.exit(f"Review link, local path or credential in {item.relative_to(bundle)}")
PY
cmp Resources/Brand/Qing.png "$widget/Contents/Resources/qing.png"
./Scripts/check-signal.sh "$app/Contents/MacOS/PartnerSignal"
unzip -tq "$output/Ember.zip"
unzip -tq "$output/LittleQing.zip"
# Run the update script only in a throwaway directory. The second pass checks rollback media.
temp="$(mktemp -d "$output/.life-check.XXXXXXXX")"
trap 'rm -rf "$temp"' EXIT
archive="Life Partner $version.zip"
updater="更新到 Life Partner $version.command"
cp "$output/$archive" "$output/$archive.sha256" "$output/$updater" "$temp/"
(
    cd "$temp"
    "./$updater" --verify
    "./$updater" --install-only
    cmp 'Life Partner.app/Contents/MacOS/Life Partner' "$app/Contents/MacOS/Life Partner"
    "./$updater" --install-only
    unzip -tq Life\ Partner-备份-*.zip
    check_rejected() {
        if "./$updater" --install-only >failure.log 2>&1; then exit 1; fi
        grep -q "$1" failure.log
    }
    info='Life Partner.app/Contents/Info.plist'
    cp "$info" valid.plist
    plutil -replace CFBundleIdentifier -string local.example.unrelated "$info"
    check_rejected '目标是其他应用'
    cp valid.plist "$info"
    plutil -replace CFBundleVersion -string "$((build + 1))" "$info"
    check_rejected '当前应用版本较新'
    cp valid.plist "$info"
    printf '%s\n' 'corrupt' >> "$archive"
    check_rejected '安装包校验失败'
    codesign --verify --strict --deep 'Life Partner.app'
)
if [[ "${1:-}" == --launch-preview ]]; then
    unset LIFEPARTNER_SMOKE_DIR LIFEPARTNER_GUARD_EDITOR
    /usr/bin/python3 - "$preview/Contents/MacOS/Life Partner Preview" <<'PY'
import subprocess, sys
check = subprocess.run([sys.argv[1], "--verify-preview"], check=True,
                       stdout=subprocess.PIPE, timeout=30, text=True)
if "PASS isolated 4.3 preview" not in check.stdout:
    sys.exit("Preview verification did not complete")
print(check.stdout.strip())
PY
fi
echo "PASS $version ($build) signatures, resources, preview, local package, backup, downgrade, foreign bundle and damaged ZIP refusal"
