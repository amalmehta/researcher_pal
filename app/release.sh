#!/usr/bin/env bash
# Build a signed, notarized ResearcherPal.app that other Macs will open without a warning.
#
#   DEVELOPER_ID="Developer ID Application: Your Name (TEAMID)" NOTARY_PROFILE=researcher-pal app/release.sh
#
# Needs, once:
#   1. A "Developer ID Application" certificate in your keychain (Apple Developer Program).
#      List what you have:   security find-identity -v -p codesigning
#   2. Notary credentials saved under a profile name (this asks for an app-specific password and stores it in
#      the keychain; this script never sees it):
#      xcrun notarytool store-credentials researcher-pal --apple-id you@example.com --team-id TEAMID
#
# Options:  --skip-notarize   sign only (to check the signature before sending anything to Apple)
# Output:   app/build/ResearcherPal-<version>.zip
set -euo pipefail
cd "$(dirname "$0")"

SKIP_NOTARIZE=0
[ "${1:-}" = "--skip-notarize" ] && SKIP_NOTARIZE=1

if [ -z "${DEVELOPER_ID:-}" ]; then
  echo "DEVELOPER_ID is not set. Your signing identities:" >&2
  security find-identity -v -p codesigning >&2 || true
  echo "Pick the one that starts with \"Developer ID Application\" and run again (see the top of this file)." >&2
  exit 1
fi
case "$DEVELOPER_ID" in
  "Developer ID Application"*) ;;
  *) echo "DEVELOPER_ID must be a \"Developer ID Application\" certificate; other kinds can't be notarized." >&2; exit 1 ;;
esac
if [ "$SKIP_NOTARIZE" = 0 ] && [ -z "${NOTARY_PROFILE:-}" ]; then
  echo "NOTARY_PROFILE is not set (see the top of this file), or pass --skip-notarize." >&2
  exit 1
fi

./make_app.sh
APP="build/ResearcherPal.app"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
ZIP="build/ResearcherPal-$VERSION.zip"

echo "== signing with the hardened runtime"
# No entitlements: the app isn't sandboxed and loads no plug-ins. It starts python and claude as child processes,
# which the hardened runtime allows.
codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID" "$APP"
codesign --verify --strict --verbose=2 "$APP"

rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"

if [ "$SKIP_NOTARIZE" = 1 ]; then
  echo "== signed, not notarized: $ZIP"
  exit 0
fi

echo "== sending to Apple's notary service (a few minutes)"
xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait

echo "== stapling the ticket"
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
spctl --assess --type execute --verbose=2 "$APP"

echo "== done: $(pwd)/$ZIP"
