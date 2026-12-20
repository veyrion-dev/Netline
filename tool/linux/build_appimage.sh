#!/usr/bin/env bash
# Netline AppImage (portable secondary format; Arch package is primary).
#
# Bundles: Flutter bundle + Xray-core. Does NOT bundle GTK3/WebKitGTK:
# WebKitGTK needs its system libexec helpers (WebKitWebProcess etc.)
# and GStreamer plugins, so the AppImage uses the host's
# webkit2gtk-4.1/gtk3/libsoup3 (documented system deps). Bundling a
# second GTK/WebKit stack would also risk ABI mixing with the host's.
set -euo pipefail

VERSION="${VERSION:-1.1.0}"
XRAY_VERSION="25.8.3"
XRAY_SHA256="f3f69cdccdf3443f25248f65bec0f621a7bd05c9d6fbbd5d9f064a8fce70f0fc"
APPIMAGETOOL_VERSION="1.9.1"
APPIMAGETOOL_SHA256="ed4ce84f0d9caff66f50bcca6ff6f35aae54ce8135408b3fa33abfc3cb384eb0"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="$ROOT/releases/linux"
mkdir -p "$ROOT/build"
WORK="$(mktemp -d "$ROOT/build/.netline-appimage.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$OUT"

if [ "${SKIP_BUILD:-0}" != "1" ]; then
  (cd "$ROOT" && flutter build linux --release -t lib/desktop_main.dart)
fi
BUNDLE="$ROOT/build/linux/x64/release/bundle"
[ -x "$BUNDLE/netline" ] || { echo "bundle missing: $BUNDLE" >&2; exit 1; }

fetch() { # url dest sha256
  if [ -n "${3:-}" ] && [ -f "$2" ]; then :; fi
  curl -fL -o "$2" "$1"
  echo "$3  $2" | sha256sum -c -
}
XRAY_ZIP="$WORK/Xray-linux-64.zip"
if [ -n "${XRAY_ZIP_PATH:-}" ]; then
  cp "$XRAY_ZIP_PATH" "$XRAY_ZIP"
  echo "$XRAY_SHA256  $XRAY_ZIP" | sha256sum -c -
else
  fetch "https://github.com/XTLS/Xray-core/releases/download/v$XRAY_VERSION/Xray-linux-64.zip" \
    "$XRAY_ZIP" "$XRAY_SHA256"
fi
mkdir -p "$WORK/xray" && (cd "$WORK/xray" && unzip -oq "$XRAY_ZIP")

APPDIR="$WORK/Netline.AppDir"
install -dm755 "$APPDIR/usr/bin" "$APPDIR/usr/share/applications" \
  "$APPDIR/usr/share/icons/hicolor/256x256/apps"
cp -r --preserve=mode,timestamps "$BUNDLE"/. "$APPDIR/usr/bin/"
install -m755 "$WORK/xray/xray" "$APPDIR/usr/bin/xray"
install -m644 "$ROOT/packaging/arch/com.ahmed.netline.desktop" \
  "$APPDIR/usr/share/applications/com.ahmed.netline.desktop"
cp "$ROOT/packaging/arch/com.ahmed.netline.desktop" "$APPDIR/netline.desktop"
sed -i 's/^Icon=.*/Icon=netline/' "$APPDIR/netline.desktop"
install -m644 "$ROOT/docs/icon.png" \
  "$APPDIR/usr/share/icons/hicolor/256x256/apps/netline.png"
cp "$ROOT/docs/icon.png" "$APPDIR/netline.png"
ln -sf netline.png "$APPDIR/.DirIcon"
cat > "$APPDIR/AppRun" <<'EOF'
#!/bin/sh
HERE="$(dirname "$(readlink -f "$0")")"
export NETLINE_XRAY="$HERE/usr/bin/xray"
exec "$HERE/usr/bin/netline" "$@"
EOF
chmod 755 "$APPDIR/AppRun" "$APPDIR/usr/bin/netline"

TOOL="$WORK/appimagetool-x86_64.AppImage"
if [ -n "${APPIMAGETOOL_PATH:-}" ]; then
  cp "$APPIMAGETOOL_PATH" "$TOOL"
  echo "$APPIMAGETOOL_SHA256  $TOOL" | sha256sum -c -
else
  fetch "https://github.com/AppImage/appimagetool/releases/download/$APPIMAGETOOL_VERSION/appimagetool-x86_64.AppImage" \
    "$TOOL" "$APPIMAGETOOL_SHA256"
fi
chmod +x "$TOOL"
# /tmp may be noexec (extract-and-run needs to exec bundled mksquashfs).
mkdir -p "$WORK/tmp"
TMPDIR="$WORK/tmp" ARCH=x86_64 "$TOOL" --appimage-extract-and-run "$APPDIR" \
  "$OUT/Netline-linux-x86_64.AppImage"
chmod +x "$OUT/Netline-linux-x86_64.AppImage"
ls -la "$OUT/Netline-linux-x86_64.AppImage"
sha256sum "$OUT/Netline-linux-x86_64.AppImage"
