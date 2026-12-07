#!/bin/sh
# Builds universal binaries, assembles dist/Hush.app, ad-hoc signs it, and
# packages the release assets:
#   dist/hush-macos-universal.zip      (Hush.app, with the CLI inside it)
#   dist/hush-cli-macos-universal.tar.gz (just the hush binary)
set -eu
cd "$(dirname "$0")/.."

sh ./scripts/build.sh

VERSION=$(sed -n 's/.*version *= *"\([^"]*\)".*/\1/p' Sources/HushCore/Version.swift | head -n 1)
[ -n "$VERSION" ] || { echo "bundle: could not read version from Sources/HushCore/Version.swift" >&2; exit 1; }

APP=dist/Hush.app
rm -rf "$APP" dist/hush-macos-universal.zip dist/hush-cli-macos-universal.tar.gz
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp dist/HushBar "$APP/Contents/MacOS/HushBar"
cp dist/hush "$APP/Contents/MacOS/hush"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>dev.hush.HushBar</string>
  <key>CFBundleName</key><string>Hush</string>
  <key>CFBundleDisplayName</key><string>Hush</string>
  <key>CFBundleExecutable</key><string>HushBar</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
plutil -lint "$APP/Contents/Info.plist" >/dev/null

# The bundled CLI is signed first so --deep does not have to guess at it.
codesign --force -s - "$APP/Contents/MacOS/hush"
codesign --force --deep -s - "$APP"
codesign --verify --deep --strict "$APP"
codesign --force -s - dist/hush

ditto -c -k --keepParent "$APP" dist/hush-macos-universal.zip
tar -C dist -czf dist/hush-cli-macos-universal.tar.gz hush

echo "bundled Hush $VERSION"
for f in dist/hush-macos-universal.zip dist/hush-cli-macos-universal.tar.gz; do
  shasum -a 256 "$f"
done
