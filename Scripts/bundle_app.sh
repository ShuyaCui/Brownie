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
mkdir -p "$CONTENTS_DIR/MacOS" "$CONTENTS_DIR/Helpers" "$CONTENTS_DIR/Resources"

cp "$APP_BIN" "$CONTENTS_DIR/MacOS/Brownie"
chmod +x "$CONTENTS_DIR/MacOS/Brownie"

cp "$HOOK_BIN" "$CONTENTS_DIR/Helpers/brownie-hook"
chmod +x "$CONTENTS_DIR/Helpers/brownie-hook"

CHROME_EXT_SRC="$ROOT_DIR/Extensions/brownie-antigravity-bridge"
CHROME_EXT_DEST="$CONTENTS_DIR/Resources/ChromeExtension"
CHROME_EXT_COPIED=0
if [[ -d "$CHROME_EXT_SRC" ]]; then
    echo "==> Bundling Chrome companion extension..."
    rm -rf "$CHROME_EXT_DEST"
    cp -R "$CHROME_EXT_SRC" "$CHROME_EXT_DEST"
    CHROME_EXT_COPIED=1
fi

ICON_PATH="$CONTENTS_DIR/Resources/AppIcon.icns"
ICON_SCRIPT="$SCRIPT_DIR/generate_app_icon.py"
ICON_TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$ICON_TMP_DIR"' EXIT
if command -v python3 >/dev/null 2>&1 && command -v iconutil >/dev/null 2>&1; then
    echo "==> Generating AppIcon.icns via iconutil..."
    TMP_ICONSET="$ICON_TMP_DIR/AppIcon.iconset"
    python3 "$ICON_SCRIPT" --iconset "$TMP_ICONSET"
    iconutil -c icns "$TMP_ICONSET" -o "$ICON_PATH"
elif command -v python3 >/dev/null 2>&1; then
    echo "==> Generating AppIcon.icns via pure-Python fallback..."
    python3 "$ICON_SCRIPT" --icns "$ICON_PATH"
else
    echo "Error: 'python3' is required to generate AppIcon.icns." >&2
    exit 1
fi

if [[ ! -s "$ICON_PATH" ]]; then
    echo "Error: failed to generate non-empty AppIcon.icns at $ICON_PATH" >&2
    exit 1
fi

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
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.brownie.app</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.developer-tools</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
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
echo "  App icon    : build/Brownie.app/Contents/Resources/AppIcon.icns"
if [[ "$CHROME_EXT_COPIED" -eq 1 ]]; then
    echo "  Chrome ext  : build/Brownie.app/Contents/Resources/ChromeExtension"
fi
echo "  Info.plist  : build/Brownie.app/Contents/Info.plist"
echo "  Code signing: $SIGN_STATUS"
echo ""
echo "Launch with:"
echo "  open build/Brownie.app"
echo ""
echo "Note: Ad-hoc signing is intended for local development and notifications."
echo "      On macOS, run 'codesign --force --deep --sign - build/Brownie.app' if re-signing manually."
