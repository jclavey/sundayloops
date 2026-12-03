#!/bin/bash
# Builds the universal (arm64 + x86_64) app, ad-hoc signs it and zips it.
#
#   scripts/build-app.sh            -> build/SundayLoops.app, dist/SundayLoops-<version>.zip
#
# The version comes from AppInfo.version in Sources/LoopCore/AppInfo.swift. The
# build number is the commit count, so each commit's build is numbered higher.
#
# Each architecture is built separately and joined with lipo: SwiftPM's
# multi-arch build (--arch arm64 --arch x86_64) doesn't support the build-tool
# plugin that compiles the Metal shaders.
set -euo pipefail
cd "$(dirname "$0")/.."

# The app's name, identifier and version live in one place.
NAME=$(sed -n 's/.*static let name = "\(.*\)"/\1/p' Sources/LoopCore/AppInfo.swift)
BUNDLE_ID=$(sed -n 's/.*static let bundleIdentifier = "\(.*\)"/\1/p' Sources/LoopCore/AppInfo.swift)
VERSION=$(sed -n 's/.*static let version = "\(.*\)"/\1/p' Sources/LoopCore/AppInfo.swift)
BUILD_NUMBER=$(git rev-list --count HEAD 2>/dev/null || echo 1)
PRODUCT=SundayLoops   # the SwiftPM executable product
MCP=sundayloops-mcp   # the MCP server for AI assistant control, beside the app's executable

for arch in arm64 x86_64; do
    echo "Building ${arch}..."
    swift build -c release --product "$PRODUCT" --triple "$arch-apple-macosx15.0"
    swift build -c release --product "$MCP" --triple "$arch-apple-macosx15.0"
done

APP="build/$NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

lipo -create \
    ".build/arm64-apple-macosx/release/$PRODUCT" \
    ".build/x86_64-apple-macosx/release/$PRODUCT" \
    -output "$APP/Contents/MacOS/$NAME"
lipo -create \
    ".build/arm64-apple-macosx/release/$MCP" \
    ".build/x86_64-apple-macosx/release/$MCP" \
    -output "$APP/Contents/MacOS/$MCP"

# Shaders: the metallib is GPU bytecode, the same for both architectures.
cmp -s .build/arm64-apple-macosx/release/SundayLoops_LoopRender.bundle/LoopShaders.metallib \
       .build/x86_64-apple-macosx/release/SundayLoops_LoopRender.bundle/LoopShaders.metallib \
    || echo "note: metallibs differ between architectures; using the x86_64 one"
cp -R .build/x86_64-apple-macosx/release/SundayLoops_LoopRender.bundle "$APP/Contents/Resources/"
cp branding/derived/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>$NAME</string>
    <key>CFBundleDisplayName</key><string>$NAME</string>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundleExecutable</key><string>$NAME</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
    <key>LSMinimumSystemVersion</key><string>15.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.graphics-design</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSSupportsAutomaticGraphicsSwitching</key><true/>
    <key>UTExportedTypeDeclarations</key>
    <array>
        <dict>
            <key>UTTypeIdentifier</key><string>$BUNDLE_ID.project</string>
            <key>UTTypeDescription</key><string>$NAME Project</string>
            <key>UTTypeConformsTo</key><array><string>com.apple.package</string></array>
            <key>UTTypeTagSpecification</key>
            <dict><key>public.filename-extension</key><array><string>mbg</string></array></dict>
        </dict>
    </array>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key><string>$NAME Project</string>
            <key>CFBundleTypeRole</key><string>Editor</string>
            <key>LSHandlerRank</key><string>Owner</string>
            <key>LSTypeIsPackage</key><true/>
            <key>LSItemContentTypes</key><array><string>$BUNDLE_ID.project</string></array>
        </dict>
    </array>
</dict>
</plist>
PLIST

# Nested code first, then the app.
codesign --force --sign - --timestamp=none "$APP/Contents/MacOS/$MCP"
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --strict --verbose=1 "$APP"

mkdir -p dist
ZIP="dist/$NAME-$VERSION.zip"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"

echo
lipo -info "$APP/Contents/MacOS/$NAME"
lipo -info "$APP/Contents/MacOS/$MCP"
echo "Built $APP and $ZIP"
