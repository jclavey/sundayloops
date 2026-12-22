#!/bin/bash
# Builds the Quick Look thumbnail extension (quicklook/, see its README) as a
# universal quicklook/build/SundayLoopsThumbnails.appex, signed with
# $SIGN_IDENTITY (a Developer ID, with the hardened runtime and a timestamp)
# or ad hoc. It isn't in the app's bundle yet: that waits for Apple signing.
#
#   scripts/build-quicklook.sh                 build it
#   scripts/build-quicklook.sh --zip FILE...   check the zip reader on project files (PNGs into results/quicklook/zip)
#   scripts/build-quicklook.sh --try [APP|""] [FILE...]
#                                              put it in a copy of APP (default: the release build, else
#                                              /Applications/SundayLoops.app) in results/quicklook, register
#                                              that copy, and draw each FILE's thumbnail with qlmanage
#   scripts/build-quicklook.sh --untry         unregister and delete the copy
set -euo pipefail
cd "$(dirname "$0")/.."
src=quicklook
out=quicklook/build
appex="$out/SundayLoopsThumbnails.appex"
tryDir=results/quicklook
tryApp="$tryDir/SundayLoops.app"
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

untry() {
  if [ -d "$tryApp" ]; then
    pluginkit -r "$tryApp/Contents/PlugIns/SundayLoopsThumbnails.appex" 2>/dev/null || true
    "$lsregister" -u "$tryApp" 2>/dev/null || true
    rm -rf "$tryApp"
  fi
  qlmanage -r cache >/dev/null 2>&1 || true
}

case "${1:-}" in
  --untry) untry; echo "Removed the trial copy."; exit 0 ;;
  --zip)
    shift
    mkdir -p "$out" results/quicklook/zip
    swiftc -O -o "$out/test-zip" "$src/ProjectZip.swift" "$src/test-zip/main.swift"
    exec "$out/test-zip" results/quicklook/zip "$@" ;;
esac

# Build: each architecture, then one universal binary.
version=$(node -p "require('./src-tauri/tauri.conf.json').version")
rm -rf "$appex"
mkdir -p "$appex/Contents/MacOS"
for arch in arm64 x86_64; do
  swiftc -O -parse-as-library -application-extension -module-name SundayLoopsThumbnails \
    -target "$arch-apple-macos11.0" \
    -framework QuickLookThumbnailing -framework ImageIO \
    -Xlinker -e -Xlinker _NSExtensionMain \
    -o "$out/SundayLoopsThumbnails-$arch" "$src/ProjectZip.swift" "$src/ThumbnailProvider.swift"
done
lipo -create -output "$appex/Contents/MacOS/SundayLoopsThumbnails" "$out"/SundayLoopsThumbnails-{arm64,x86_64}
mkdir -p "$appex/Contents/Resources"
cp src-tauri/icons/128x128@2x.png "$appex/Contents/Resources/badge.png"   # the corner mark: the app icon (a copy from the brand master)
sed "s/\$(VERSION)/$version/g" "$src/Info.plist" > "$appex/Contents/Info.plist"
plutil -lint -s "$appex/Contents/Info.plist"

identity="${SIGN_IDENTITY:--}"
if [ "$identity" = "-" ]; then
  codesign --force --sign - --entitlements "$src/Thumbnails.entitlements" "$appex"
else
  codesign --force --sign "$identity" --options runtime --timestamp --entitlements "$src/Thumbnails.entitlements" "$appex"
fi
codesign --verify --strict "$appex"
echo "Built $appex ($version, $(lipo -archs "$appex/Contents/MacOS/SundayLoopsThumbnails"), signed: $identity)"

[ "${1:-}" = "--try" ] || exit 0
shift

# Try it: a copy of the app with the extension inside, registered with macOS.
app="${1:-}"
if [ -n "$app" ] && [ -d "$app" ]; then shift
elif [ $# -gt 0 ] && [ -z "$app" ]; then shift; app=""; fi
if [ -n "$app" ]; then :
elif [ -d src-tauri/target/universal-apple-darwin/release/bundle/macos/SundayLoops.app ]; then app=src-tauri/target/universal-apple-darwin/release/bundle/macos/SundayLoops.app
else app=/Applications/SundayLoops.app; fi
untry
mkdir -p "$tryDir"
ditto "$app" "$tryApp"
mkdir -p "$tryApp/Contents/PlugIns"
ditto "$appex" "$tryApp/Contents/PlugIns/SundayLoopsThumbnails.appex"
# Sign the app around it again (ad hoc, keeping what it had).
codesign --force --sign - --preserve-metadata=entitlements,requirements,flags,runtime "$tryApp"
codesign --verify --strict --deep "$tryApp"
"$lsregister" -f -R "$tryApp"
pluginkit -a "$tryApp/Contents/PlugIns/SundayLoopsThumbnails.appex"
qlmanage -r cache >/dev/null 2>&1 || true
sleep 1
echo "Registered (from $app):"
pluginkit -m -v -i uk.clavey.sundayloops.thumbnails || echo "  not found by pluginkit"
# Through the Quick Look service (-x), as Finder does: in qlmanage's own process the extension never answers.
for f in "$@"; do
  qlmanage -x -t -s 512 -o "$tryDir" "$f" >/dev/null 2>&1 & ql=$!
  for _ in $(seq 20); do sleep 1; kill -0 $ql 2>/dev/null || break; done
  kill $ql 2>/dev/null || true
  png="$tryDir/$(basename "$f").png"
  if [ -f "$png" ]; then echo "  $png  $(sips -g pixelWidth -g pixelHeight "$png" | awk '/pixel/ {printf "%s ", $2}')"
  else echo "  no thumbnail for $f"; fi
done
echo "Undo with: scripts/build-quicklook.sh --untry"
