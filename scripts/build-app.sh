#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_CONFIG="release"
MAKE_DMG=false
UNIVERSAL=false

for arg in "$@"; do
  case "$arg" in
    debug|release) BUILD_CONFIG="$arg" ;;
    --dmg) MAKE_DMG=true ;;
    --universal) UNIVERSAL=true ;;
  esac
done

APP_NAME="CursorAI"
APP_VERSION="${APP_VERSION:-1.0.0}"
APP_BUNDLE="$ROOT_DIR/dist/$APP_NAME.app"
ICON_PATH="$ROOT_DIR/Resources/AppIcon.icns"

mkdir -p "$ROOT_DIR/Resources" "$ROOT_DIR/dist"

if [[ ! -f "$ICON_PATH" ]]; then
  echo "🎨 Generating AppIcon.icns..."
  swift "$ROOT_DIR/scripts/generate-icon.swift" "$ROOT_DIR/Resources"
  iconutil -c icns "$ROOT_DIR/Resources/AppIcon.iconset" -o "$ICON_PATH"
fi

cd "$ROOT_DIR"
if [[ "$UNIVERSAL" == true ]]; then
  echo "🔨 Building $APP_NAME ($BUILD_CONFIG, universal arm64 + x86_64)..."
  swift build -c "$BUILD_CONFIG" --arch arm64
  swift build -c "$BUILD_CONFIG" --arch x86_64
  ARM_BIN="$(swift build -c "$BUILD_CONFIG" --arch arm64 --show-bin-path)/$APP_NAME"
  X64_BIN="$(swift build -c "$BUILD_CONFIG" --arch x86_64 --show-bin-path)/$APP_NAME"
  BIN_PATH="$ROOT_DIR/dist/$APP_NAME-universal"
  lipo -create "$ARM_BIN" "$X64_BIN" -output "$BIN_PATH"
else
  echo "🔨 Building $APP_NAME ($BUILD_CONFIG)..."
  swift build -c "$BUILD_CONFIG"
  BIN_PATH="$(swift build -c "$BUILD_CONFIG" --show-bin-path)/$APP_NAME"
fi
if [[ ! -f "$BIN_PATH" ]]; then
  echo "❌ Binary not found at $BIN_PATH"
  exit 1
fi

echo "📦 Packaging $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
if [[ "$UNIVERSAL" == true ]]; then
  rm -f "$BIN_PATH"
fi
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
if [[ "$BUILD_CONFIG" == "release" ]]; then
  strip -x "$APP_BUNDLE/Contents/MacOS/$APP_NAME" 2>/dev/null || true
fi

cp "$ICON_PATH" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

cat > "$APP_BUNDLE/Contents/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>$APP_NAME</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.local.cursor-ai</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>$APP_NAME</string>
    <key>CFBundleDisplayName</key>
    <string>$APP_NAME</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$APP_VERSION</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSScreenCaptureUsageDescription</key>
    <string>CursorAI captures the screen region you drag-select so you can ask AI about it.</string>
</dict>
</plist>
EOF

# macOS ties Accessibility and Screen Recording to the signature. An ad-hoc signature changes with
# every build, so the permissions are lost; a fixed certificate keeps them.
SIGN_IDENTITY="CursorAI Local"
if ! security find-identity -p codesigning | grep -q "\"$SIGN_IDENTITY\""; then
  SIGN_IDENTITY="-"
  echo "⚠️  No \"CursorAI Local\" certificate: signing ad-hoc, permissions must be granted again after this build"
  echo "   Run ./scripts/create-signing-cert.sh once to avoid that"
fi
echo "🔏 Code signing $APP_BUNDLE ($SIGN_IDENTITY)..."
codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
touch "$APP_BUNDLE"
echo "✅ App ready: $APP_BUNDLE ($(du -sh "$APP_BUNDLE" | cut -f1))"

if [[ "$MAKE_DMG" == true ]]; then
  DMG_PATH="$ROOT_DIR/dist/$APP_NAME-$APP_VERSION.dmg"
  STAGING_DIR="$(mktemp -d)"
  trap 'rm -rf "$STAGING_DIR"' EXIT
  cp -R "$APP_BUNDLE" "$STAGING_DIR/$APP_NAME.app"
  ln -s /Applications "$STAGING_DIR/Applications"
  rm -f "$DMG_PATH"
  hdiutil create -volname "$APP_NAME" -srcfolder "$STAGING_DIR" -ov -format UDZO "$DMG_PATH" >/dev/null
  echo "✅ DMG ready: $DMG_PATH ($(du -sh "$DMG_PATH" | cut -f1))"
fi
