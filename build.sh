#!/bin/sh
# Build Brol.app into build/. Installing is left to the caller. Arguments are extra build settings (NAME=value).
set -eu
cd "$(dirname "$0")"
python3 -I scripts/merge-strings.py
xcodegen generate --quiet
nice -n 19 xcodebuild -project Brol.xcodeproj -scheme Brol -configuration Release -derivedDataPath build -jobs "${JOBS:-4}" -quiet "$@" build
echo "build/Build/Products/Release/Brol.app"
