#!/usr/bin/env bash
# Build ResearcherPal.app. Run from anywhere:
#
#   app/make_app.sh            # release build into app/build/ResearcherPal.app
#   app/make_app.sh --run      # build, then open it
#
# Needs Xcode's Swift toolchain. The app itself needs the `claude` CLI on your PATH.
set -euo pipefail
cd "$(dirname "$0")"

CONFIG=release
APP="build/ResearcherPal.app"

echo "== building"
swift build -c "$CONFIG"
BIN="$(swift build -c "$CONFIG" --show-bin-path)/ResearcherPal"

echo "== assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/ResearcherPal"

# The skills' scripts travel inside the app, so its own calls (knowledge graph, downloads, checks) never depend on
# where the skills are linked from. Claude Code still reads the installed skills itself.
echo "== bundling the skills' scripts"
for skill in ../skills/*/; do
  [ -d "$skill/scripts" ] || continue
  mkdir -p "$APP/Contents/Resources/skills/$(basename "$skill")"
  cp -R "$skill/scripts" "$APP/Contents/Resources/skills/$(basename "$skill")/scripts"
done
find "$APP/Contents/Resources/skills" -name '__pycache__' -prune -exec rm -rf {} + 2>/dev/null || true

echo "== drawing the icon"
ICONSET="build/AppIcon.iconset"
rm -rf "$ICONSET"
mkdir -p "$ICONSET"
swift make_icon.swift "build/icon_1024.png" >/dev/null
for px in 16 32 128 256 512; do
  sips -z $px $px "build/icon_1024.png" --out "$ICONSET/icon_${px}x${px}.png" >/dev/null
  sips -z $((px * 2)) $((px * 2)) "build/icon_1024.png" --out "$ICONSET/icon_${px}x${px}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Researcher Pal</string>
  <key>CFBundleDisplayName</key><string>Researcher Pal</string>
  <key>CFBundleIdentifier</key><string>com.researcherpal.app</string>
  <key>CFBundleExecutable</key><string>ResearcherPal</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>VERSION_HERE</string>
  <key>CFBundleVersion</key><string>BUILD_HERE</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>MIT licensed</string>
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key><string>PDF document</string>
      <key>CFBundleTypeRole</key><string>Viewer</string>
      <key>LSItemContentTypes</key><array><string>com.adobe.pdf</string></array>
    </dict>
  </array>
</dict>
</plist>
PLIST
# The version is the newest v* tag (1.0 without one); the build number counts commits.
VERSION="${RP_VERSION:-$(git describe --tags --abbrev=0 --match 'v*' 2>/dev/null | sed 's/^v//')}"
BUILD="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
sed -i '' -e "s/VERSION_HERE/${VERSION:-1.0}/" -e "s/BUILD_HERE/${BUILD}/" "$APP/Contents/Info.plist"

# Ad-hoc signature: enough for this Mac, not for distribution.
codesign --force --sign - "$APP" >/dev/null 2>&1 || echo "   (codesign skipped)"

echo "== done: $(cd "$(dirname "$APP")" && pwd)/$(basename "$APP")"
[ "${1:-}" = "--run" ] && open "$APP"
exit 0
