#!/bin/sh
# Install the app built by build.sh in /Applications, keeping the widgets placed in Notification Center.
#
# macOS deletes placed widgets when their extension is gone for 20 seconds, which a plain copy into /Applications can
# cause. The steps are those of SelfUpdate.handOverScript in w0ts/mac-app-kit; here the result is checked too.
set -eu
cd "$(dirname "$0")/.."
new="$PWD/build/Build/Products/Release/Brol.app"
app="/Applications/Brol.app"
aside="/Applications/.Brol.app.new"
old="/Applications/Brol.app.previous"
keep="$PWD/worktrees/install"        # git-ignored: the replaced app and the widget list from before
list="$HOME/Library/Containers/com.apple.notificationcenterui/Data/Library/Preferences/com.apple.notificationcenterui.plist"
register=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
widgets=io.github.w0ts.brol.widgets

placed() {
  python3 -I -c 'import plistlib,sys
with open(sys.argv[1], "rb") as f: items = plistlib.load(f).get("widgets", {}).get("instances", [])
print(sum(sys.argv[2].encode() in item for item in items))' "$list" "$widgets"
}

add_extensions() {
  for extension in "$app"/Contents/PlugIns/*.appex; do
    pluginkit -m -v | grep -qF "$extension" && continue
    echo "adding $extension"
    pluginkit -a "$extension"
  done
}

codesign --verify --deep --strict "$new"
# An unsigned build has no app group, so its widgets would be empty.
codesign -dv "$new" 2>&1 | grep -q '^TeamIdentifier=[A-Z0-9]\{10\}$' || { echo "not signed with a team: $new" >&2; exit 1; }

mkdir -p "$keep"
cp -p "$list" "$keep/widgets-before.plist"
before="$(placed)"

rm -rf "$aside" "$old"
ditto "$new" "$aside"
codesign --verify --deep --strict "$aside"

if [ -d "$app" ]; then
  # A zip, so macOS does not see a second Brol with the same widgets.
  rm -f "$keep/previous.zip"
  ditto -c -k --keepParent "$app" "$keep/previous.zip"
fi

pid="$(pgrep -f "^$app/Contents/MacOS/Brol\$" || true)"
if [ -n "$pid" ]; then
  kill -TERM "$pid"
  tries=0
  while kill -0 "$pid" 2>/dev/null; do
    tries=$((tries + 1))
    [ "$tries" -le 40 ] || { echo "Brol did not quit; nothing was changed" >&2; rm -rf "$aside"; exit 1; }
    sleep 0.5
  done
fi

if [ -d "$app" ]; then mv "$app" "$old"; fi
if ! mv "$aside" "$app"; then
  if [ -d "$old" ]; then mv "$old" "$app"; fi
  echo "could not move the new app in; the old one is back" >&2
  exit 1
fi
rm -rf "$old"
pkill -f "^$app/Contents/PlugIns/" || true
"$register" -f "$app"
add_extensions
open "$app"
echo "installed; watching the widgets for 30 s"
# macOS can drop an extension a moment after it was added.
second=0
while [ "$second" -lt 30 ]; do sleep 1; add_extensions; second=$((second + 1)); done
pluginkit -m -v -i "$widgets" | grep -q "$app/" || { echo "macOS does not list Brol's widgets" >&2; exit 1; }
after="$(placed)"
echo "widgets placed: $before before, $after after"
[ "$after" -ge "$before" ] || { echo "widgets were lost; the old list is in $keep/widgets-before.plist" >&2; exit 1; }
