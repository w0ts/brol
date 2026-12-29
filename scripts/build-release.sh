#!/bin/bash
# The app for a release, and build/extras with the licences of the code in it. The release workflow of w0ts/mac-app-kit
# calls it, then notarizes and packages what mac-app.json names. Environment (all optional):
#   VERSION, BUILD_NUMBER   the app's version (default: the ones in project.yml)
#   DEVELOPER_ID_APP, DEVELOPMENT_TEAM, CODESIGN_KEYCHAIN   signs with this Developer ID from this keychain; without
#                           them the identity comes from Local.xcconfig, or it is ad hoc
#   JOBS                    parallel build jobs
set -euo pipefail
cd "$(dirname "$0")/.."

# Xcode signs, so that each extension keeps its own entitlements. Notarizing needs a secure timestamp, and the keychain
# is named because the Mac may have the same certificate in its login keychain.
if [ -n "${DEVELOPER_ID_APP:-}" ]; then
  [ ! -e Local.xcconfig ] || { echo "Local.xcconfig is in the way: it holds this machine's own identity" >&2; exit 1; }
  trap 'rm -f Local.xcconfig' EXIT
  printf '%s\n' "CODE_SIGN_IDENTITY = $DEVELOPER_ID_APP" "DEVELOPMENT_TEAM = ${DEVELOPMENT_TEAM:?is not set}" \
    "OTHER_CODE_SIGN_FLAGS = --timestamp${CODESIGN_KEYCHAIN:+ --keychain $CODESIGN_KEYCHAIN}" > Local.xcconfig
fi

rm -rf build/Build/Products/Release build/extras
./build.sh ${VERSION:+"MARKETING_VERSION=$VERSION"} ${BUILD_NUMBER:+"CURRENT_PROJECT_VERSION=$BUILD_NUMBER"}
app="build/Build/Products/Release/Brol.app"
codesign --verify --deep --strict "$app"
lipo -archs "$app/Contents/MacOS/Brol"

# The licences ask to come along with the binary: Brol's, the submodules' and the Swift packages'.
licences="build/extras/Licences"
mkdir -p "$licences"
cp LICENSE "$licences/Brol.txt"
cp Modules/Logitech/Logitech-NOTICE.txt "$licences/OpenLogi.txt"
cp Modules/Monitor/Monitor-NOTICE.txt "$licences/Stats and macmon.txt"
cp Vendor/MyWidgets/data/TIDE-DATA-NOTICE.txt "$licences/Tide data.txt"
cp Vendor/Murmuration/helpers/source/LICENSE "$licences/Murmuration.txt"
cp Vendor/Murmuration/helpers/source/THIRD-PARTY-NOTICES "$licences/Murmuration libraries.txt"
for dir in Vendor/* build/SourcePackages/checkouts/*; do
  for file in "$dir"/LICENSE* "$dir"/license* "$dir"/NOTICE*; do
    [ -f "$file" ] || continue
    base="$(basename "$file")"
    cp "$file" "$licences/$(basename "$dir")-${base%.*}.txt"
  done
done
ls "$licences"
