#!/bin/sh
# Build SyncMapper.app.  Usage: tools/make-app.sh [out-dir]   (UNIVERSAL=1 for Apple silicon + Intel)
set -e
OUT=${1:-build}
if [ -n "$UNIVERSAL" ]; then
  swift build -c release --arch arm64 --arch x86_64
  BIN=.build/apple/Products/Release/SyncMapper
else
  swift build -c release
  BIN=.build/release/SyncMapper
fi
VER=$(git rev-parse --short HEAD 2>/dev/null || echo dev)
SHORT=${VERSION:-0.1-dev}
if [ -n "$VERSION" ]; then NAME="SyncMapper $SHORT"; else NAME="SyncMapper $SHORT $VER"; fi
APP="$OUT/$NAME.app"
rm -rf "$OUT"/SyncMapper*.app
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/SyncMapper"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>SyncMapper</string>
  <key>CFBundleIdentifier</key><string>com.nakayasu.syncmapper</string>
  <key>CFBundleExecutable</key><string>SyncMapper</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$SHORT</string>
  <key>CFBundleVersion</key><string>$VER</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>UTExportedTypeDeclarations</key><array><dict>
    <key>UTTypeIdentifier</key><string>com.nakayasu.syncmap</string>
    <key>UTTypeDescription</key><string>SyncMapper show</string>
    <key>UTTypeConformsTo</key><array><string>public.json</string></array>
    <key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>syncmap</string></array></dict>
  </dict></array>
  <key>CFBundleDocumentTypes</key><array><dict>
    <key>CFBundleTypeName</key><string>SyncMapper show</string>
    <key>CFBundleTypeRole</key><string>Editor</string>
    <key>LSHandlerRank</key><string>Owner</string>
    <key>LSItemContentTypes</key><array><string>com.nakayasu.syncmap</string></array>
  </dict></array>
</dict></plist>
PLIST
codesign --force --sign - "$APP"
echo "$APP"
