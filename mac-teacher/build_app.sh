#!/bin/bash
# Builds "SEditor Teacher.app" (native macOS teacher app) into ./build.
# The app bundles the Node server (server.js + production node_modules, English dictionary only) and starts it for "Host a session".
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$(cd .. && pwd)"
swift build -c release
APP="build/SEditor Teacher.app"
rm -rf "$APP" build/icon.iconset build/stage
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/server" build/stage
cp .build/release/SEditorTeacher "$APP/Contents/MacOS/SEditorTeacher"

# --- bundled server (no optional GPL/LGPL dictionaries)
cp "$ROOT"/server.js "$ROOT"/testresults.js "$ROOT"/grading.js "$ROOT"/package.json "$ROOT"/package-lock.json build/stage/
cp -R "$ROOT"/public build/stage/public
(cd build/stage && npm install --omit=dev --omit=optional --no-audit --no-fund --silent)
rm -rf build/stage/node_modules/.package-lock.json
cp -R build/stage/. "$APP/Contents/Resources/server/"
cp "$ROOT/LICENSE" "$ROOT/THIRD_PARTY_NOTICES.md" "$APP/Contents/Resources/"
for d in "$APP"/Contents/Resources/server/node_modules/dictionary-*/; do cp "$d/license" "$APP/Contents/Resources/LICENSE-$(basename "$d").txt" 2>/dev/null || true; done

swift tools/make_icon.swift build/icon.iconset
iconutil -c icns build/icon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>SEditor Teacher</string>
  <key>CFBundleDisplayName</key><string>SEditor Teacher</string>
  <key>CFBundleIdentifier</key><string>app.seditor.teacher</string>
  <key>CFBundleExecutable</key><string>SEditorTeacher</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSLocalNetworkUsageDescription</key><string>SEditor Teacher talks to the students' computers on your school network.</string>
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoads</key><true/></dict>
</dict></plist>
PLIST
codesign --force --deep --sign - "$APP" 2>&1 | tail -1 || true
echo "Built $APP"
