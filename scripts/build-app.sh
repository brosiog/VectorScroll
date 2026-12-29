#!/bin/bash
# Build VectorScroll.app (host architecture) into dist/.
# Requires: Swift 6 toolchain (Xcode Command Line Tools or full Xcode).
# Signs with "Developer ID Application:" if present, else "Apple Development:",
# else ad hoc. Ad-hoc-only signatures are rejected by Gatekeeper when launched
# via Siri/Spotlight ("restricted on this device"); an Apple-issued identity
# gives a stable TeamIdentifier so a one-time "Open Anyway" persists.
# Grant Input Monitoring + Accessibility to the bundle once.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product VectorScroll

# Liquid Glass app icon (rendered, not committed as binary)
swift scripts/make-icons.swift dist/VectorScroll.iconset
iconutil -c icns dist/VectorScroll.iconset -o dist/VectorScroll.icns

APP="dist/VectorScroll.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp ".build/release/VectorScroll" "$APP/Contents/MacOS/VectorScroll"
cp dist/VectorScroll.icns "$APP/Contents/Resources/VectorScroll.icns"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleExecutable</key><string>VectorScroll</string>
    <key>CFBundleIconFile</key><string>VectorScroll</string>
    <key>CFBundleIdentifier</key><string>com.local.VectorScroll</string>
    <key>CFBundleName</key><string>VectorScroll</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

# Pick the best available codesigning identity, best first.
SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
  | awk -F'"' '/Developer ID Application:/ {print $2; exit}')" \
|| true
if [ -z "${SIGN_IDENTITY:-}" ]; then
  SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
    | awk -F'"' '/Apple Development:/ {print $2; exit}')" \
  || true
fi
if [ -n "${SIGN_IDENTITY:-}" ]; then
  echo "Signing with: $SIGN_IDENTITY"
  codesign --force --deep --sign "$SIGN_IDENTITY" "$APP"
else
  echo "No Apple-issued identity found; signing ad hoc (Gatekeeper may block Siri/Spotlight launches)."
  codesign --force --deep --sign - "$APP"
fi
codesign --verify --deep --strict "$APP"
echo "Built $APP"
