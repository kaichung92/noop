#!/usr/bin/env bash
#
# Build an unsigned NOOP .ipa on this Mac for SideStore / AltStore, without GitHub Actions.
# Same Release build and packaging as .github/workflows/fork-testing-build.yml, except the watch app
# is not built at all (the workflow builds it and then strips it; building it locally needs the watchOS
# platform installed in Xcode). The bundle id is pinned to the production com.noopapp prefix so the
# result installs over an existing NOOP and keeps its data.
#
# Usage:
#   Tools/build-sideload-ipa.sh [output.ipa]     # default: ~/Desktop/NOOP-toolbox.ipa

set -euo pipefail
cd "$(dirname "$0")/.."

OUT="${1:-$HOME/Desktop/NOOP-toolbox.ipa}"
OUT="$(cd "$(dirname "$OUT")" && pwd)/$(basename "$OUT")"   # absolute, since zip runs from build/
SPEC="project.sideload.yml"

# Put the normal project back afterwards, so Xcode keeps building the watch app as usual.
# Also restore the tracked Info.plists xcodegen rewrites, so the next `git pull` isn't blocked by them.
cleanup() {
  rm -f "$SPEC"
  xcodegen generate >/dev/null 2>&1 || true
  git ls-files -m -- '*Info.plist' | xargs git checkout -- 2>/dev/null || true
}
trap cleanup EXIT

# Drop only the NOOPiOS → NOOPWatch embed dependency.
grep -v '^      - target: NOOPWatch$' project.yml > "$SPEC"
xcodegen generate --spec "$SPEC"

echo "Building NOOPiOS (Release, unsigned)…"
xcodebuild -quiet -scheme NOOPiOS -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath build/dd \
  BUNDLE_ID_PREFIX=com.noopapp DEVELOPMENT_TEAM= \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  build

APP=$(find build/dd/Build/Products/Release-iphoneos -maxdepth 1 -name '*.app' -type d | head -1)
test -n "$APP" || { echo ".app (iphoneos) not found" >&2; exit 1; }
rm -rf "$APP/Watch"
Tools/prepare-ios-sideload-app.sh "$APP"

rm -rf build/Payload && mkdir build/Payload && cp -R "$APP" build/Payload/
rm -f "$OUT"
(cd build && zip -qr "$OUT" Payload)
echo "✅ Done: $OUT ($(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Info.plist"))"
