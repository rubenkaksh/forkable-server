#!/usr/bin/env bash
# Fetches the pinned Needle 2 static libraries into native/needle/ and builds a
# host dylib for `flutter test`. The libraries are ~13.5 MB each (model weights
# are embedded), so they are gitignored and fetched instead of committed.
#
# Run from anywhere: server_base_flutter/tool/fetch_needle.sh
set -euo pipefail

REV=32e9e3a93b205f786929697446ae669cf0a84579
BASE="https://huggingface.co/Cactus-Compute/needle2/resolve/${REV}"
DEST="$(cd "$(dirname "$0")/.." && pwd)/native/needle"

fetch() { # <remote path> <local path> <sha256>
  local remote=$1 local_path=$2 sha=$3
  if [[ -f "$local_path" ]] && echo "$sha  $local_path" | shasum -a 256 -c --status; then
    return
  fi
  mkdir -p "$(dirname "$local_path")"
  curl -sSfL -o "$local_path" "$BASE/$remote"
  echo "$sha  $local_path" | shasum -a 256 -c --status \
    || { echo "checksum mismatch: $remote" >&2; rm -f "$local_path"; exit 1; }
}

fetch macos-arm64/needle.h     "$DEST/needle.h"                    cb7a720eba7bc895b5bbfa5d6f6fc635906938fdc569eb2520a2c09ba06d9eed
fetch macos-arm64/libneedle.a  "$DEST/macos-arm64/libneedle.a"     5b59f1281f9a25a99c5f32dd3c3b0fdb794fec17a375cb05b64a815c05d24019
fetch ios-arm64/libneedle.a    "$DEST/ios-arm64/libneedle.a"       d650326b0526cbae6a9b90cd29c630785c1f84448123b5cc519309b28c9d2d01
fetch ios-sim-arm64/libneedle.a "$DEST/ios-sim-arm64/libneedle.a"  53c9f666df634697f9f484454ca1b5dcbf5e9630a0b7b710e2e00ce1630028fc

# Host dylib so `flutter test` can load the real engine via DynamicLibrary.open.
# The libs target macOS 26; the "built for newer macOS" linker warning is expected.
if [[ ! -f "$DEST/host/libneedle.dylib" || "$DEST/macos-arm64/libneedle.a" -nt "$DEST/host/libneedle.dylib" ]]; then
  mkdir -p "$DEST/host"
  clang -shared -o "$DEST/host/libneedle.dylib" -Wl,-all_load \
    "$DEST/macos-arm64/libneedle.a" -lc++ 2>&1 | grep -v 'built for newer' || true
fi

echo "needle ready in $DEST"
