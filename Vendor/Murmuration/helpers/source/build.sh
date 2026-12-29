#!/bin/bash
# On the Mac: builds the program that shows its screen in the goggles.  build.sh <folder for the two files>
# Both have to stay together. macOS asks once for the right to record the screen: for the app that starts it, as Terminal.
set -euo pipefail
to="$(mkdir -p "${1:?where to}" && cd "$1" && pwd)"
cd "$(dirname "$0")"
# without this computer's folders in it
RUSTFLAGS="${RUSTFLAGS:-} --remap-path-prefix=$HOME=/home" cargo build --release --locked
cp "${CARGO_TARGET_DIR:-target}/release/tg-mirror" "$to/"
swiftc -O -swift-version 5 -warnings-as-errors -o "$to/tg-mirror-capture" capture/main.swift
echo "$to/tg-mirror"
