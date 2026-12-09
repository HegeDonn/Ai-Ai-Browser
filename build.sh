#!/bin/bash
#
# build.sh — Compile Ai-Ai Browser into a native macOS .app bundle.
#
# Usage:   ./build.sh          (then: open "build/Ai-Ai Browser.app")
#
set -e
cd "$(dirname "$0")"

APP_NAME="Ai-Ai Browser"
ARCH=$(uname -m)
# Build outside the project folder: Desktop is iCloud-synced, and the file
# provider re-stamps xattrs on the bundle, which breaks codesign.
BUILD_DIR="${AIAI_BUILD_DIR:-$HOME/Library/Caches/aiai-build}"
APP="$BUILD_DIR/$APP_NAME.app"

# ── Icon: generate .icns from the mascot PNG once ───────────────────────
if [ ! -f "Resources/icon.icns" ]; then
    echo "==> Generating icon.icns from aiai-icon.png..."
    ICONSET=$(mktemp -d)/icon.iconset
    mkdir -p "$ICONSET"
    for SIZE in 16 32 64 128 256 512; do
        sips -z $SIZE $SIZE "Resources/aiai-icon.png" --out "$ICONSET/icon_${SIZE}x${SIZE}.png" >/dev/null 2>&1
    done
    for SIZE in 16 32 128 256; do
        DOUBLE=$((SIZE * 2))
        sips -z $DOUBLE $DOUBLE "Resources/aiai-icon.png" --out "$ICONSET/icon_${SIZE}x${SIZE}@2x.png" >/dev/null 2>&1
    done
    iconutil -c icns "$ICONSET" -o "Resources/icon.icns"
    rm -rf "$(dirname "$ICONSET")"
fi

# ── Compile ──────────────────────────────────────────────────────────────
echo "==> Compiling ($ARCH)..."
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# CommandLineTools 27+ omits libSwiftUIMacros.dylib needed by MacOSX27.sdk;
# prefer MacOSX26.sdk (matching our deployment target) when building via CLT.
SDK_FLAGS=()
DEV_DIR=$(xcode-select -p 2>/dev/null || true)
if [ "$DEV_DIR" = "/Library/Developer/CommandLineTools" ] \
   && [ ! -f "$DEV_DIR/usr/lib/swift/host/plugins/libSwiftUIMacros.dylib" ] \
   && [ -d "$DEV_DIR/SDKs/MacOSX26.sdk" ]; then
    SDK_FLAGS=(-sdk "$DEV_DIR/SDKs/MacOSX26.sdk")
fi

swiftc \
    "${SDK_FLAGS[@]}" \
    -O \
    -swift-version 5 \
    -target "$ARCH-apple-macos26.0" \
    Sources/*.swift \
    -o "$APP/Contents/MacOS/$APP_NAME"

swiftc \
    "${SDK_FLAGS[@]}" \
    -O \
    -swift-version 5 \
    -target "$ARCH-apple-macos26.0" \
    Sources/MCPProtocol.swift \
    MCP/main.swift \
    -o "$APP/Contents/MacOS/aiai-mcp"

# ── Assemble bundle ──────────────────────────────────────────────────────
cp Info.plist "$APP/Contents/"
printf 'APPL????' > "$APP/Contents/PkgInfo"
cp Resources/icon.icns Resources/aiai-icon.png "$APP/Contents/Resources/"
cp Resources/help-guide.md "$APP/Contents/Resources/"
cp Resources/destroy.js "$APP/Contents/Resources/"

# ── Sign (ad-hoc — fine for a personal app) ──────────────────────────────
# iCloud's file provider re-stamps xattrs on Desktop folders, which makes
# codesign fail intermittently — strip and retry once if needed.
xattr -cr "$APP"
codesign --force --sign - "$APP/Contents/MacOS/aiai-mcp" 2>/dev/null || true
if ! codesign --force --sign - "$APP" 2>/dev/null; then
    sleep 1
    xattr -cr "$APP"
    codesign --force --sign - "$APP/Contents/MacOS/aiai-mcp"
    codesign --force --sign - "$APP"
fi

# Register with LaunchServices and bump mtime so Finder shows icon.icns
# immediately even inside ~/Library/Caches.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP" 2>/dev/null || true
touch "$APP"

echo ""
echo "==> Done: $PWD/$APP"
echo "    Run it:      open \"$APP\""
echo "    Install it:  drag to /Applications"
