#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"
cd "$ROOT_DIR"

if ! command -v swift >/dev/null 2>&1; then
    echo "Error: 'swift' toolchain not found." >&2
    echo "Brownie requires macOS 14.0+ (Sonoma) with Swift 5.10+ / Xcode Command Line Tools." >&2
    echo "Install with: xcode-select --install" >&2
    exit 1
fi

echo "==> Building release binaries (swift build -c release)..."
swift build -c release

BIN_DIR="$(swift build -c release --show-bin-path 2>/dev/null || true)"
APP_BIN=""
HOOK_BIN=""
for dir in "$BIN_DIR" "$ROOT_DIR/.build/release" "$ROOT_DIR/.build/out/Products/Release"; do
    if [[ -n "$dir" && -f "$dir/Brownie" && -f "$dir/brownie-hook" ]]; then
        APP_BIN="$dir/Brownie"
        HOOK_BIN="$dir/brownie-hook"
        break
    fi
done

if [[ -z "$APP_BIN" || ! -f "$APP_BIN" ]]; then
    echo "Error: missing release binary 'Brownie' (checked: ${BIN_DIR:-<empty>}, $ROOT_DIR/.build/release, $ROOT_DIR/.build/out/Products/Release)" >&2
    exit 1
fi

if [[ -z "$HOOK_BIN" || ! -f "$HOOK_BIN" ]]; then
    echo "Error: missing release helper binary 'brownie-hook'" >&2
    exit 1
fi

APP_DIR="$ROOT_DIR/build/Brownie.app"
CONTENTS_DIR="$APP_DIR/Contents"

echo "==> Assembling $APP_DIR..."
rm -rf "$APP_DIR"
mkdir -p "$CONTENTS_DIR/MacOS" "$CONTENTS_DIR/Helpers"

cp "$APP_BIN" "$CONTENTS_DIR/MacOS/Brownie"
chmod +x "$CONTENTS_DIR/MacOS/Brownie"

cp "$HOOK_BIN" "$CONTENTS_DIR/Helpers/brownie-hook"
chmod +x "$CONTENTS_DIR/Helpers/brownie-hook"

cat > "$CONTENTS_DIR/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>Brownie</string>
    <key>CFBundleDisplayName</key>
    <string>Brownie</string>
    <key>CFBundleExecutable</key>
    <string>Brownie</string>
    <key>CFBundleIdentifier</key>
    <string>com.brownie.app</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSUserNotificationAlertStyle</key>
    <string>alert</string>
</dict>
</plist>
EOF

SIGN_STATUS="skipped (codesign not available; run on macOS: codesign --force --deep --sign - build/Brownie.app)"
if command -v codesign >/dev/null 2>&1; then
    echo "==> Ad-hoc signing $APP_DIR..."
    codesign --force --deep --sign - "$APP_DIR"
    SIGN_STATUS="ad-hoc signed (codesign --force --deep --sign - build/Brownie.app)"
fi

echo ""
echo "Done! Assembled: build/Brownie.app"
echo "  Main binary : build/Brownie.app/Contents/MacOS/Brownie"
echo "  Hook helper : build/Brownie.app/Contents/Helpers/brownie-hook"
echo "  Info.plist  : build/Brownie.app/Contents/Info.plist"
echo "  Code signing: $SIGN_STATUS"
echo ""
echo "Launch with:"
echo "  open build/Brownie.app"
echo ""
echo "Note: Ad-hoc signing is intended for local development and notifications."
echo "      On macOS, run 'codesign --force --deep --sign - build/Brownie.app' if re-signing manually."
