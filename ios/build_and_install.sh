#!/bin/bash
# Build and install RGBDepthStreamer to a connected iPhone
# Prerequisites: Xcode installed, iPhone connected via USB, Apple ID signed in Xcode

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT="${SCRIPT_DIR}/RGBDepthStreamer.xcodeproj"
SCHEME="RGBDepthStreamer"

echo "=== Step 1: Checking environment ==="
if ! command -v xcodebuild &> /dev/null; then
    echo "ERROR: xcodebuild not found. Install full Xcode from the Mac App Store."
    exit 1
fi

echo "Xcode: $(xcodebuild -version | head -1)"

# Find connected device
DEVICE_ID=$(xcrun xctrace list devices 2>/dev/null | grep -oE '[0-9a-fA-F]{40}' | head -1 || true)
if [ -z "$DEVICE_ID" ]; then
    echo "ERROR: No iPhone found. Connect your iPhone via USB and unlock it."
    echo "Available devices:"
    xcrun xctrace list devices 2>/dev/null || true
    exit 1
fi
echo "Device: $DEVICE_ID"

echo ""
echo "=== Step 2: Building app ==="
xcodebuild \
    -project "$PROJECT" \
    -scheme "$SCHEME" \
    -destination "id=${DEVICE_ID}" \
    -configuration Debug \
    -allowProvisioningUpdates \
    build 2>&1 | xcpretty || xcodebuild \
    -project "$PROJECT" \
    -scheme "$SCHEME" \
    -destination "id=${DEVICE_ID}" \
    -configuration Debug \
    -allowProvisioningUpdates \
    build

if [ $? -ne 0 ]; then
    echo ""
    echo "ERROR: Build failed. Check the error messages above."
    echo "Common issues:"
    echo "  1. Open Xcode first: open ${PROJECT}"
    echo "  2. In Xcode, go to Signing & Capabilities, select your Apple ID team"
    echo "  3. Make sure your iPhone is unlocked and trusts this computer"
    exit 1
fi

echo ""
echo "=== Step 3: Installing to device ==="
# Find the built .app
APP_PATH=$(find ~/Library/Developer/Xcode/DerivedData -name "${SCHEME}.app" -path "*/Debug-iphoneos/*" 2>/dev/null | head -1)

if [ -z "$APP_PATH" ]; then
    echo "ERROR: Could not find built .app. Look in Xcode's DerivedData."
    exit 1
fi

echo "App: $APP_PATH"

# Use devicectl to install (Xcode 15+)
if command -v devicectl &> /dev/null; then
    devicectl device install app --device "$DEVICE_ID" "$APP_PATH"
    echo ""
    echo "=== Done! ==="
    echo "The app is installed on your iPhone."
else
    echo ""
    echo "=== Build complete! ==="
    echo "To install, open Xcode:"
    echo "  open ${PROJECT}"
    echo "  Then press Cmd+R to build and run on your device."
fi

echo ""
echo "=== PC Receiver ==="
echo "On your PC, run:"
echo "  cd pc && pip install -r requirements.txt && python receiver.py"
echo "Then open the app on iPhone, enter the PC's IP address, and tap Connect."
