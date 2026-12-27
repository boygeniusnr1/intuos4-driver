#!/bin/bash
# Builds "build/Intuos4 Driver.app". Signing with a stable identity keeps the
# driver's privacy permissions across rebuilds; set SIGN_ID to choose one.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
products="$(swift build -c release --show-bin-path)"
identity="${SIGN_ID:-$(security find-identity -v -p codesigning | awk '/Apple Development|Developer ID Application/ {print $2; exit}')}"

# bundle <executable> <app name> <bundle id> <version> <menu bar only: true|false>
bundle() {
    local app="build/$2.app"
    rm -rf "$app"
    mkdir -p "$app/Contents/MacOS"
    cp "$products/$1" "$app/Contents/MacOS/"
    cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>$3</string>
    <key>CFBundleName</key><string>$2</string>
    <key>CFBundleExecutable</key><string>$1</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$4</string>
    <key>CFBundleVersion</key><string>$4</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>LSUIElement</key><$5/>
</dict>
</plist>
PLIST
    codesign --force --sign "${identity:--}" "$app"
    codesign --verify --strict "$app"
    echo "Built $app"
}

bundle Intuos4Driver "Intuos4 Driver" local.intuos4-driver 1.1 true
