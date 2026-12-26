#!/bin/bash
# Builds Brol.app and leaves in dist/, each with its .sha256 and holding the app and the licences of the code in it:
#   Brol-<version>.dmg   what people download
#   Brol-<version>.zip   what the app's own updater installs (Sources/BrolKit/Updates)
# The app is signed with the identity in Local.xcconfig, ad hoc without one. Environment (all optional):
#   TAG            release tag vX.Y.Z: the app's version (default: the one in project.yml)
#   BUILD_NUMBER   CFBundleVersion
#   JOBS           parallel build jobs
#   NOTARY_APPLE_ID, NOTARY_TEAM_ID, NOTARY_PASSWORD   all three: the app and the disk image are notarized and stapled
#   DEVELOPER_ID_APP, CODESIGN_KEYCHAIN   signs the disk image (see Vendor/caps-canaveral/packaging/macos/sign.sh)
set -euo pipefail
cd "$(dirname "$0")/.."

# The disk image comes last: say so now rather than after the build.
python3 -c 'import sys; sys.exit(sys.version_info < (3, 11))' || { echo "the disk image needs Python 3.11 or later" >&2; exit 1; }

SETTINGS=()
if [ -n "${TAG:-}" ]; then
  [[ "$TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "tag $TAG is not vX.Y.Z" >&2; exit 1; }
  SETTINGS+=("MARKETING_VERSION=${TAG#v}")
fi
[ -z "${BUILD_NUMBER:-}" ] || SETTINGS+=("CURRENT_PROJECT_VERSION=$BUILD_NUMBER")

./build.sh ${SETTINGS[@]+"${SETTINGS[@]}"}
APP="build/Build/Products/Release/Brol.app"
codesign --verify --deep --strict "$APP"
lipo -archs "$APP/Contents/MacOS/Brol"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

if [ -n "${NOTARY_APPLE_ID:-}" ] && [ -n "${NOTARY_TEAM_ID:-}" ] && [ -n "${NOTARY_PASSWORD:-}" ]; then
  credentials=(--apple-id "$NOTARY_APPLE_ID" --team-id "$NOTARY_TEAM_ID" --password "$NOTARY_PASSWORD")
  ditto -c -k --keepParent "$APP" "$work/notarize.zip"
  # --wait exits 0 on a rejected submission too, so read the status.
  xcrun notarytool submit "$work/notarize.zip" "${credentials[@]}" --wait --output-format json > "$work/notary.json"
  status="$(plutil -extract status raw -o - "$work/notary.json")"
  if [ "$status" != Accepted ]; then
    echo "notarization: $status" >&2
    xcrun notarytool log "$(plutil -extract id raw -o - "$work/notary.json")" "${credentials[@]}" >&2 || true
    exit 1
  fi
  xcrun stapler staple "$APP"
  spctl --assess --type execute --verbose=2 "$APP"
else
  echo "NOTARY_* not all set: not notarized" >&2
fi

# The licences ask to come along with the binary: Brol's, the submodules' and the Swift packages'.
NAME="Brol-$VERSION"
licences="$work/$NAME/Licences"
mkdir -p "$licences"
cp LICENSE "$licences/Brol.txt"
cp Modules/Logitech/Logitech-NOTICE.txt "$licences/OpenLogi.txt"
cp Modules/Monitor/Monitor-NOTICE.txt "$licences/Stats and macmon.txt"
cp Vendor/MyWidgets/data/TIDE-DATA-NOTICE.txt "$licences/Tide data.txt"
for dir in Vendor/* build/SourcePackages/checkouts/*; do
  for file in "$dir"/LICENSE* "$dir"/license* "$dir"/NOTICE*; do
    [ -f "$file" ] || continue
    base="$(basename "$file")"
    cp "$file" "$licences/$(basename "$dir")-${base%.*}.txt"
  done
done
ditto "$APP" "$work/$NAME/Brol.app"

rm -rf dist
mkdir dist
# No extended attributes: plain unzip would leave them in the app as ._ files, which breaks its signature.
ditto -c -k --norsrc --noextattr --noqtn --noacl "$work/$NAME" "dist/$NAME.zip"
packaging/dmg/make-dmg.sh "$work/$NAME" "dist/$NAME.dmg"
Vendor/caps-canaveral/packaging/macos/sign.sh "dist/$NAME.dmg"
(cd dist && for file in "$NAME.dmg" "$NAME.zip"; do shasum -a 256 "$file" > "$file.sha256"; done)
ls "$licences"
echo "packaged: dist/$NAME.dmg and .zip"
