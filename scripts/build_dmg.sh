#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_NAME="FolderMonitor"
VERSION="${VERSION:-1.0.0}"
UNIVERSAL=true
SKIP_BUILD=false

if [[ -z "${DEVELOPER_DIR:-}" && -d "/Applications/Xcode.app/Contents/Developer" ]]; then
  export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
fi

for arg in "$@"; do
  case "$arg" in
    --native)
      UNIVERSAL=false
      ;;
    --universal)
      UNIVERSAL=true
      ;;
    --skip-build)
      SKIP_BUILD=true
      ;;
    --version=*)
      VERSION="${arg#*=}"
      ;;
  esac
done

ARCH_SUFFIX="universal"
if [[ "$UNIVERSAL" == false ]]; then
  ARCH_SUFFIX="$(uname -m)"
fi

if [[ "$SKIP_BUILD" == false ]]; then
  if [[ "$UNIVERSAL" == true ]]; then
    "$ROOT_DIR/scripts/build_app.sh" --universal --version="$VERSION"
  else
    "$ROOT_DIR/scripts/build_app.sh" --version="$VERSION"
  fi
fi

APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
if [[ ! -d "$APP_BUNDLE" ]]; then
  echo "Error: $APP_BUNDLE not found" >&2
  exit 1
fi

DMG_FINAL="$DIST_DIR/${APP_NAME}-${VERSION}-${ARCH_SUFFIX}.dmg"
STAGE_DIR="$(mktemp -d "/tmp/${APP_NAME}-dmg-stage.XXXXXX")"
RW_DMG="$(mktemp "/tmp/${APP_NAME}-rw.XXXXXX").dmg"
MOUNT_POINT="/Volumes/${APP_NAME}"
ATTACHED_DEV=""

cleanup() {
  if [[ -n "$ATTACHED_DEV" ]]; then
    hdiutil detach "$ATTACHED_DEV" -quiet 2>/dev/null || hdiutil detach "$ATTACHED_DEV" -force -quiet 2>/dev/null || true
  fi
  rm -rf "$STAGE_DIR" "$RW_DMG"
}
trap cleanup EXIT

# Detach any leftover volume with the same name
if [[ -d "$MOUNT_POINT" ]]; then
  hdiutil detach "$MOUNT_POINT" -force -quiet 2>/dev/null || true
fi

echo "==> Staging DMG contents..."
mkdir -p "$STAGE_DIR/.background"
cp -R "$APP_BUNDLE" "$STAGE_DIR/$APP_NAME.app"
ln -s /Applications "$STAGE_DIR/Applications"

swift "$ROOT_DIR/scripts/generate_dmg_bg.swift" "$STAGE_DIR/.background/background.png"

# Copy app icon as mounted volume icon
if [[ -f "$APP_BUNDLE/Contents/Resources/AppIcon.icns" ]]; then
  cp "$APP_BUNDLE/Contents/Resources/AppIcon.icns" "$STAGE_DIR/.VolumeIcon.icns"
fi

echo "==> Creating temporary read-write disk image..."
rm -f "$RW_DMG" "$DMG_FINAL"
hdiutil create \
  -volname "$APP_NAME" \
  -srcfolder "$STAGE_DIR" \
  -ov \
  -format UDRW \
  -fs HFS+ \
  -size 64m \
  "$RW_DMG"

echo "==> Mounting read-write image to apply Finder layout..."
ATTACH_OUT="$(hdiutil attach -readwrite -noverify -noautoopen "$RW_DMG")"
ATTACHED_DEV="$(echo "$ATTACH_OUT" | awk '/\/Volumes\// {print $1; exit}')"
MOUNT_POINT="$(echo "$ATTACH_OUT" | awk -F'\t' '/\/Volumes\// {print $NF; exit}')"

# Mark custom volume icon if SetFile is available
if command -v SetFile >/dev/null 2>&1 && [[ -f "$MOUNT_POINT/.VolumeIcon.icns" ]]; then
  SetFile -c icnC "$MOUNT_POINT/.VolumeIcon.icns" || true
  SetFile -a C "$MOUNT_POINT" || true
fi

# Configure Finder drag-to-Applications window layout when a GUI session is available
if [[ -z "${CI:-}" ]]; then
  echo "==> Applying Finder icon-view window layout..."
  osascript <<APPLESCRIPT || echo "Warning: Finder layout script skipped (non-interactive session)"
tell application "Finder"
  tell disk "$APP_NAME"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {180, 140, 800, 540}
    set viewOptions to the icon view options of container window
    set arrangement of viewOptions to not arranged
    set icon size of viewOptions to 108
    set background picture of viewOptions to file ".background:background.png"
    set position of item "$APP_NAME.app" of container window to {165, 185}
    set position of item "Applications" of container window to {455, 185}
    close
    open
    update without registering applications
    delay 1
    close
  end tell
end tell
APPLESCRIPT
fi

# Ensure hidden background folder stays hidden and flush filesystem buffers
chflags hidden "$MOUNT_POINT/.background" 2>/dev/null || true
sync
sleep 1

echo "==> Detaching temporary image..."
hdiutil detach "$ATTACHED_DEV" -quiet || hdiutil detach "$ATTACHED_DEV" -force -quiet
ATTACHED_DEV=""

echo "==> Compressing final DMG: $DMG_FINAL..."
hdiutil convert "$RW_DMG" \
  -format UDZO \
  -imagekey zlib-level=9 \
  -ov \
  -o "$DMG_FINAL"

if [[ "${CODESIGN_IDENTITY:--}" != "-" ]]; then
  codesign --force --timestamp --sign "$CODESIGN_IDENTITY" "$DMG_FINAL"
fi

echo "==> Generating SHA256 checksum..."
(cd "$DIST_DIR" && shasum -a 256 "$(basename "$DMG_FINAL")" > SHA256SUMS.txt)

echo "==> Created: $DMG_FINAL"
cat "$DIST_DIR/SHA256SUMS.txt"
