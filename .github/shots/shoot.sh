#!/bin/bash
# Installs the app in the iPhone 17 Pro simulator with made-up data and photographs the Toolbox tab.
set -uo pipefail
APP=$(find build/dd/Build/Products/Debug-iphonesimulator -maxdepth 1 -name '*.app' -type d | grep -vi watch | head -1)
ID=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$APP/Info.plist")
UDID=$(xcrun simctl list devices available -j | python3 -c '
import json, sys, re
d = json.load(sys.stdin)["devices"]
runs = sorted((k for k in d if "iOS" in k), key=lambda k: [int(x) for x in re.findall(r"\d+", k)], reverse=True)
print(next(x["udid"] for name in ("iPhone 17 Pro", "iPhone 16 Pro") for k in runs for x in d[k] if x["name"] == name))')
echo "app $APP, id $ID, simulator $UDID"
mkdir -p shots
T0=$(date +%s); S0=$SECONDS
restore() { sudo date -u "$(date -u -r $((T0 + SECONDS - S0)) +%m%d%H%M%Y.%S)" >/dev/null; }
trap restore EXIT
sudo systemsetup -setusingnetworktime off >/dev/null 2>&1
xcrun simctl boot "$UDID"; xcrun simctl bootstatus "$UDID" -b | tail -1
xcrun simctl ui "$UDID" appearance dark
xcrun simctl install "$UDID" "$APP"

sudo date -u 122414052026 >/dev/null; date -u
OPTS=(--demo-seed -theme.appearance dark -shot.hub YES)
# The first launch fills the app's database with its own demo account.
xcrun simctl launch "$UDID" "$ID" "${OPTS[@]}"; sleep 30
xcrun simctl io "$UDID" screenshot shots/00-first-launch.png
AS="$(xcrun simctl get_app_container "$UDID" "$ID" data)/Library/Application Support"; ls "$AS"

# scene <name> <seed> <clock> [launch options]
scene() {
  local name=$1 seed=$2 clock=$3; shift 3
  xcrun simctl terminate "$UDID" "$ID" 2>/dev/null
  sudo date -u "$clock" >/dev/null
  rm -f "$AS"/toolbox-*.json; cp .github/shots/seeds/"$seed"/*.json "$AS"/
  xcrun simctl launch "$UDID" "$ID" "${OPTS[@]}" "$@" >/dev/null || echo "$name did not launch"
  sleep 9
  xcrun simctl io "$UDID" screenshot "shots/$name.png" >/dev/null 2>&1 && echo "$name at $(date -u +%H:%M)"
}
scene 01-today start 122414052026 -shot.hub NO
scene 02-today-scrolled start 122414052026 -shot.hub NO -shot.bottom YES
scene 03-hub start 122414052026
scene 04-hub-done done 122421402026
scene 05-body start 122414052026 -shot.hub NO -shot.body YES
scene 06-coach start 122414052026 -shot.hub NO -shot.tab 3 -ai.dataConsent YES
scene 07-coach-chat start 122414052026 -shot.hub NO -shot.tab 3 -shot.chat YES -ai.dataConsent YES
scene 08-food start 122414052026 -shot.hub NO -shot.food YES
scene 09-trends start 122414052026 -shot.hub NO -shot.tab 1
scene 10-more start 122414052026 -shot.hub NO -shot.tab 4
scene 11-month start 122414052026 -shot.month YES
xcrun simctl ui "$UDID" appearance light; OPTS=(--demo-seed -theme.appearance light -shot.hub YES)
scene 12-today-light start 122414052026 -shot.hub NO
restore; trap - EXIT; date -u

for f in shots/*.png; do
  n=$(basename "$f" .png); sips -s format jpeg -s formatOptions 65 --resampleWidth 804 "$f" --out "shots/$n.jpg" >/dev/null
  echo "@@SHOT $n"; base64 -i "shots/$n.jpg" | fold -w 6000; echo "@@END"
done
