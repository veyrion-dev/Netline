#!/usr/bin/env bash
# Package a built Netline.app into a .dmg with an /Applications symlink.
# The .app is UNSIGNED and NOT notarized (no paid Apple Developer account
# is wired up). Gatekeeper wording for users lives in
# docs/desktop-windows-macos.md. This script never signs anything.
#
# Usage: packaging/macos/make-dmg.sh <path-to.app> <output.dmg>
set -euo pipefail

APP="${1:?usage: make-dmg.sh <path-to.app> <output.dmg>}"
DMG="${2:?usage: make-dmg.sh <path-to.app> <output.dmg>}"

if [ ! -d "$APP" ]; then
  echo "error: $APP is not an .app bundle" >&2
  exit 1
fi

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
cp "$(dirname "$0")/README-UNSIGNED.txt" "$STAGE/" 2>/dev/null || true

rm -f "$DMG"
hdiutil create \
  -volname "Netline" \
  -srcfolder "$STAGE" \
  -ov -format UDZO \
  "$DMG"

echo "Created $DMG"
