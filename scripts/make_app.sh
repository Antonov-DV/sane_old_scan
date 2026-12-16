#!/bin/bash
# Сборка SaneOldScan.app из SwiftPM-пакета.
# Использование:
#   scripts/make_app.sh            — собрать бандл в build/SaneOldScan.app
#   scripts/make_app.sh --install  — собрать и скопировать в /Applications
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="SaneOldScan"
APP_DIR="build/${APP_NAME}.app"

echo "▶ swift build -c release"
swift build -c release

rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp ".build/release/${APP_NAME}" "$APP_DIR/Contents/MacOS/${APP_NAME}"
if [[ -f "Resources/${APP_NAME}.icns" ]]; then
    cp "Resources/${APP_NAME}.icns" "$APP_DIR/Contents/Resources/${APP_NAME}.icns"
fi

cat > "$APP_DIR/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>SaneOldScan</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIdentifier</key>
    <string>ru.local.saneoldscan</string>
    <key>CFBundleVersion</key>
    <string>1.0</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleIconFile</key>
    <string>${APP_NAME}</string>
    <key>CFBundleDevelopmentRegion</key>
    <string>ru</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
PLIST

echo "▶ codesign (ad-hoc)"
codesign --force --sign - "$APP_DIR"

echo "Готово: $APP_DIR"

if [[ "${1:-}" == "--install" ]]; then
    echo "▶ Установка в /Applications"
    rm -rf "/Applications/${APP_NAME}.app"
    cp -R "$APP_DIR" /Applications/
    echo "Установлено: /Applications/${APP_NAME}.app"
fi
