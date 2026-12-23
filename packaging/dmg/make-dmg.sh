#!/bin/bash
# Usage: packaging/dmg/make-dmg.sh <folder> <out.dmg>
#
# Makes the disk image people download from a folder holding Brol.app and Licences. dmgbuild writes the window's
# layout straight into the image, so no Finder window opens. Not create-dmg: it has Finder save the layout, and
# Finder on macOS 27.3 leaves out the background and the icon size.
set -euo pipefail

[ $# -eq 2 ] || { echo "usage: $0 <folder> <out.dmg>" >&2; exit 1; }
folder="$1"
out="$2"
here="$(cd "$(dirname "$0")" && pwd)"
[ -d "$folder/Brol.app" ] && [ -d "$folder/Licences" ] || { echo "$folder needs Brol.app and Licences" >&2; exit 1; }

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

python3 -m venv "$tmp/venv"
"$tmp/venv/bin/pip" install --quiet --disable-pip-version-check --require-hashes -r "$here/requirements.txt"

# One TIFF holding both resolutions, so Retina screens get the @2x image.
tiffutil -cathidpicheck "$here/background.png" "$here/background@2x.png" -out "$tmp/background.tiff" >/dev/null

rm -f "$out"
"$tmp/venv/bin/dmgbuild" -s "$here/settings.py" -D "folder=$folder" -D "background=$tmp/background.tiff" Brol "$out"
