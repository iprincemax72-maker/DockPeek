#!/bin/bash
set -e

APP="DockPeek"
BUILD="build"
BUNDLE="$BUILD/$APP.app"

echo "=== Building $APP ==="

rm -rf "$BUILD"
mkdir -p "$BUNDLE/Contents/MacOS" "$BUNDLE/Contents/Resources"

cp Resources/Info.plist "$BUNDLE/Contents/Info.plist"

echo "Compiling..."
swiftc \
    Sources/main.swift \
    Sources/WindowInfo.swift \
    Sources/WindowManager.swift \
    Sources/DockWatcher.swift \
    Sources/PreviewView.swift \
    Sources/PreviewPanel.swift \
    Sources/AppDelegate.swift \
    -framework Cocoa \
    -framework SwiftUI \
    -framework ApplicationServices \
    -framework ScreenCaptureKit \
    -O \
    -o "$BUNDLE/Contents/MacOS/$APP"

echo "Signing with DockPeek Developer certificate..."
codesign --force --sign "DockPeek Developer" --identifier "com.dockpeek.app" --timestamp=none "$BUNDLE"

echo ""
echo "=== Build successful! ==="
echo "App: $BUNDLE"
echo ""
echo "To run:  open $BUNDLE"
echo ""
echo "Hover over any Dock icon to see its open windows."
echo "Click a preview to focus that window."
echo "Hover a preview and click X to close that window."
echo ""
echo "NOTE: Grant Accessibility permission when prompted."
echo "      Screen Recording permission is needed for thumbnails"
echo "      (System Settings > Privacy & Security > Screen Recording)."
