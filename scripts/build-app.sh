#!/bin/zsh
set -euo pipefail

ROOT_DIR="${0:A:h:h}"
VERSION="${VERSION:-0.1.0}"
ARCH_MODE="${ARCH:-arm64}" # arm64 | x86_64 | universal
SIGN_IDENTITY="${SIGN_IDENTITY:--}"

DIST_DIR="${ROOT_DIR}/dist"
APP_NAME="AGY Proxy"
APP_DIR="${DIST_DIR}/${APP_NAME}.app"
CONTENTS_DIR="${APP_DIR}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

cd "$ROOT_DIR"
rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

echo "==> Building AGYProxy (${ARCH_MODE}, min macOS 14.0)..."
case "$ARCH_MODE" in
  arm64)
    swift build -c release --arch arm64 --product AGYProxy
    BIN_SRC="$(swift build -c release --arch arm64 --show-bin-path)/AGYProxy"
    ;;
  x86_64)
    swift build -c release --arch x86_64 --product AGYProxy
    BIN_SRC="$(swift build -c release --arch x86_64 --show-bin-path)/AGYProxy"
    ;;
  universal)
    swift build -c release --arch arm64 --arch x86_64 --product AGYProxy
    BIN_SRC="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/AGYProxy"
    ;;
  *)
    print -u2 -- "Unsupported ARCH=${ARCH_MODE} (use arm64, x86_64, or universal)"
    exit 2
    ;;
esac

cp -f "$BIN_SRC" "${MACOS_DIR}/AGYProxy"
chmod 755 "${MACOS_DIR}/AGYProxy"

echo "==> Generating custom AppIcon.icns..."
TMP_ICON_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ICON_ROOT"' EXIT
/usr/bin/swift "${ROOT_DIR}/scripts/make-icon.swift" "${TMP_ICON_ROOT}/AppIcon.iconset"
/usr/bin/iconutil -c icns "${TMP_ICON_ROOT}/AppIcon.iconset" -o "${RESOURCES_DIR}/AppIcon.icns"

cat > "${CONTENTS_DIR}/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleDisplayName</key>
  <string>${APP_NAME}</string>
  <key>CFBundleExecutable</key>
  <string>AGYProxy</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon.icns</string>
  <key>CFBundleIdentifier</key>
  <string>local.agy-proxy.menubar</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>${APP_NAME}</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
PLIST

echo "==> Signing ${APP_DIR} (identity: ${SIGN_IDENTITY})..."
if [[ "$SIGN_IDENTITY" == "-" ]]; then
  /usr/bin/codesign --force --deep --sign - "$APP_DIR"
else
  /usr/bin/codesign --force --deep --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP_DIR"
fi

echo "==> Packaging DMG..."
DMG_STAGING="${TMP_ICON_ROOT}/dmg"
DMG_PATH="${DIST_DIR}/AGY-Proxy-${VERSION}-${ARCH_MODE}.dmg"
mkdir -p "$DMG_STAGING"
cp -R "$APP_DIR" "${DMG_STAGING}/${APP_NAME}.app"
ln -s /Applications "${DMG_STAGING}/Applications"

rm -f "$DMG_PATH"
/usr/bin/hdiutil create \
  -volname "${APP_NAME} ${VERSION}" \
  -srcfolder "$DMG_STAGING" \
  -ov \
  -format UDZO \
  "$DMG_PATH"

echo "==> Done:"
echo "  App: ${APP_DIR}"
echo "  DMG: ${DMG_PATH}"
