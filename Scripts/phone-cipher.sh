#!/bin/bash
# The ready-to-use browser bundle is checked in. Rebuild only when updating
# the local copy of noble-ciphers. Normal Swift app builds need no network or Node.
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
mkdir -p .build/phone-cipher Resources/Phone
cd .build/phone-cipher
npm install --ignore-scripts --no-audit --no-fund --no-save @noble/ciphers@2.5.0 esbuild@0.25.10
echo 'export { chacha20poly1305 } from "@noble/ciphers/chacha.js";' > entry.mjs
node_modules/.bin/esbuild entry.mjs --bundle --minify --format=iife --target=es2020 --global-name=LPCipher \
  --banner:js='/*! @noble/ciphers 2.5.0 | MIT | See LICENSE.txt */' --outfile="$root/Resources/Phone/cipher.js"
cp node_modules/@noble/ciphers/LICENSE "$root/Resources/Phone/LICENSE.txt"
