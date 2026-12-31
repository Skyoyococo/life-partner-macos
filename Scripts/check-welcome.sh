#!/bin/bash
# Use a temporary ledger, local test events, sample artwork and a private pasteboard.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build
export LIFEPARTNER_SMOKE_DIR="$PWD/.build/welcome"
mkdir -p "$LIFEPARTNER_SMOKE_DIR"
unset LP_CATALOG LIFEPARTNER_GUARD_EDITOR
export LP_WELCOME=1 NSUnbufferedIO=YES
app="$(swift build --show-bin-path)/LifePartner"
LP_CATALOG=1 "$app"
exec "$app"
