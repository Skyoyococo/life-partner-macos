#!/bin/bash
# Test against temporary records, a private pasteboard, a disposable browser
# and our own process's windows. No camera, LAN listener or global input.
set -euo pipefail
cd "$(dirname "$0")/.."
swift test
swift build
./Scripts/check-signal.sh
binary="$(swift build --show-bin-path)/LifePartner"
export LIFEPARTNER_SMOKE_DIR="$PWD/.build/smoke"
if [[ "${LP_OFFSCREEN:-0}" == 1 ]]; then
    export LIFEPARTNER_SMOKE_DIR="$PWD/.build/offscreen"
fi
mkdir -p "$LIFEPARTNER_SMOKE_DIR"
export NSUnbufferedIO=YES
unset LP_COMPANION LP_FAST LP_WELCOME LP_CATALOG LP_RECORD_GUIDE LP_TOOLS32 LP_EDITION LP_PARTNER LP_JOURNAL LP_PHONE LP_STUDIO LP_WORKBENCH LIFEPARTNER_LIVE_ONLY LIFEPARTNER_FOCUS_ONLY LIFEPARTNER_GUARD_EDITOR
LP_TOOLS32=1 "$binary"
LP_EDITION=1 "$binary"
LP_PARTNER=1 "$binary"
LP_JOURNAL=1 "$binary"
LP_WORKBENCH=1 "$binary"
LP_STUDIO=1 "$binary"
LP_CAPTION=1 LP_PINS=1 LP_MOTION=1 LIFEPARTNER_LIVE_ONLY=1 "$binary"
LP_PHONE=1 "$binary"
LP_COMPANION=1 "$binary"
echo "PASS Life Partner toolbox · UI snapshots at $LIFEPARTNER_SMOKE_DIR"
