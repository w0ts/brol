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

running() { pgrep -f "^$app/Contents/MacOS/Brol\$" || true; }

# Whether the Brol that runs was started from the file that is in /Applications now.
runs_installed() {
  now="$(running)"
  [ -n "$now" ] && lsof -a -p "$now" -d txt -Fi 2>/dev/null | grep -qx "i$(stat -f %i "$app/Contents/MacOS/Brol")"
}

quit() {
  kill -TERM "$1" 2>/dev/null || return 0
  tries=0
  while kill -0 "$1" 2>/dev/null; do
    tries=$((tries + 1))
    [ "$tries" -le 40 ] || return 1
    sleep 0.5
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

pid="$(running)"
if [ -n "$pid" ]; then
  quit "$pid" || { echo "Brol did not quit; nothing was changed" >&2; rm -rf "$aside"; exit 1; }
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
# macOS's MenuBarAgent can start Brol again the moment it quits, from the app that is being replaced (2026-12-27).
attempt=0
until sleep 1; runs_installed; do
  attempt=$((attempt + 1))
  [ "$attempt" -le 5 ] || { echo "the Brol that runs is not the installed one" >&2; exit 1; }
  pid="$(running)"
  if [ -n "$pid" ]; then echo "an old Brol was running; starting the new one"; quit "$pid" || true; fi
  open "$app"
done
echo "installed; watching the widgets for 30 s"
# macOS can drop an extension a moment after it was added.
second=0
while [ "$second" -lt 30 ]; do sleep 1; add_extensions; second=$((second + 1)); done
pluginkit -m -v -i "$widgets" | grep -q "$app/" || { echo "macOS does not list Brol's widgets" >&2; exit 1; }
after="$(placed)"
echo "widgets placed: $before before, $after after"
[ "$after" -ge "$before" ] || { echo "widgets were lost; the old list is in $keep/widgets-before.plist" >&2; exit 1; }
