#!/usr/bin/env bash
# Netline Linux packages from one Flutter build (GitHub release assets).
# Primary: Arch .pkg.tar.zst (CachyOS/Arch). Also: portable .tar.gz,
# .deb, .rpm. AppImage is separate: tool/linux/build_appimage.sh.
#
# The Arch package is assembled in pacman format (.PKGINFO/.MTREE +
# payload, zstd) so it can be produced on non-Arch hosts; on Arch,
# packaging/arch/PKGBUILD (makepkg -si) builds the same layout from
# source. System deps (verified via ldd): gtk3, webkit2gtk-4.1,
# libsoup3. Xray-core is bundled (pinned official release, SHA-256
# verified below); Netline ships no VPN servers/configs.
set -euo pipefail

VERSION="${VERSION:-1.1.0}"
PKGREL="${PKGREL:-1}"
XRAY_VERSION="25.8.3"
XRAY_SHA256="f3f69cdccdf3443f25248f65bec0f621a7bd05c9d6fbbd5d9f064a8fce70f0fc"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="$ROOT/releases/linux"
mkdir -p "$ROOT/build"
WORK="$(mktemp -d "$ROOT/build/.netline-pkg.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$OUT"

# --- build -------------------------------------------------------------
if [ "${SKIP_BUILD:-0}" != "1" ]; then
  (cd "$ROOT" && flutter build linux --release -t lib/desktop_main.dart)
fi
BUNDLE="$ROOT/build/linux/x64/release/bundle"
[ -x "$BUNDLE/netline" ] || { echo "bundle missing: $BUNDLE" >&2; exit 1; }

# --- Xray (pinned, verified) -------------------------------------------
XRAY_ZIP="$WORK/Xray-linux-64.zip"
if [ -n "${XRAY_ZIP_PATH:-}" ]; then
  cp "$XRAY_ZIP_PATH" "$XRAY_ZIP"
else
  curl -fL -o "$XRAY_ZIP" \
    "https://github.com/XTLS/Xray-core/releases/download/v$XRAY_VERSION/Xray-linux-64.zip"
fi
echo "$XRAY_SHA256  $XRAY_ZIP" | sha256sum -c -
mkdir -p "$WORK/xray" && (cd "$WORK/xray" && unzip -oq "$XRAY_ZIP")
chmod +x "$WORK/xray/xray"

# --- stage payload tree (usr/ layout) ------------------------------------
STAGE="$WORK/stage"
install -dm755 "$STAGE/usr/lib/netline" "$STAGE/usr/bin"
cp -r --preserve=mode,timestamps "$BUNDLE"/. "$STAGE/usr/lib/netline/"
install -m755 "$WORK/xray/xray" "$STAGE/usr/lib/netline/xray"
printf '#!/bin/sh\nexec /usr/lib/netline/netline "$@"\n' > "$STAGE/usr/bin/netline"
chmod 755 "$STAGE/usr/bin/netline" "$STAGE/usr/lib/netline/netline"
install -Dm644 "$ROOT/packaging/arch/com.ahmed.netline.desktop" \
  "$STAGE/usr/share/applications/com.ahmed.netline.desktop"
install -Dm644 "$ROOT/docs/icon.png" \
  "$STAGE/usr/share/icons/hicolor/256x256/apps/netline.png"
find "$STAGE" -type d -exec chmod 755 {} +
install -Dm644 "$WORK/xray/LICENSE" \
  "$STAGE/usr/share/licenses/netline/LICENSE-Xray"

# --- portable tar.gz -----------------------------------------------------
PORTABLE="$WORK/netline-$VERSION-linux-x86_64"
mkdir -p "$PORTABLE"
cp -r --preserve=mode,timestamps "$BUNDLE"/. "$PORTABLE/"
install -m755 "$WORK/xray/xray" "$PORTABLE/xray"
install -m644 "$ROOT/packaging/arch/com.ahmed.netline.desktop" "$PORTABLE/"
install -m644 "$ROOT/docs/icon.png" "$PORTABLE/netline.png"
cat > "$PORTABLE/README-linux.txt" <<EOF
Netline $VERSION for Linux x86_64 (portable)
Run: ./netline
System dependencies: GTK3, WebKitGTK 4.1, libsoup3
  Arch/CachyOS: sudo pacman -S gtk3 webkit2gtk-4.1 libsoup3
  Debian/Ubuntu: sudo apt install libgtk-3-0 libwebkit2gtk-4.1-0 libsoup-3.0-0
  Fedora: sudo dnf install gtk3 webkit2gtk4.1 libsoup3
Optional for media playback: GStreamer base/good plugins.
Xray-core $XRAY_VERSION is bundled for the V2Ray client (no servers
included; import your own vmess/vless/trojan/ss links in the app).
Temp mail needs your own provider credentials (Settings in the app);
no key or shared account is included.
EOF
tar --owner=0 --group=0 --numeric-owner -C "$WORK" -czf "$OUT/netline-$VERSION-linux-x86_64.tar.gz" \
  "netline-$VERSION-linux-x86_64"
echo "tar.gz: $OUT/netline-$VERSION-linux-x86_64.tar.gz"

# --- Arch .pkg.tar.zst (pacman format) -----------------------------------
PKG="$WORK/archpkg"
cp -r --preserve=mode,timestamps "$STAGE" "$PKG"
SIZE="$(du -sb "$STAGE" | cut -f1)"
cat > "$PKG/.PKGINFO" <<EOF
pkgname = netline
pkgbase = netline
pkgver = $VERSION-$PKGREL
pkgdesc = Private browser on WebKitGTK with built-in ad/tracker blocking, temp mail (user-configured provider) and a V2Ray/Xray client
url = https://github.com/veyrion-dev/Netline
builddate = $(date +%s)
packager = Veyrion
size = $SIZE
arch = x86_64
license = custom
license = MPL-2.0
depend = gtk3
depend = webkit2gtk-4.1
depend = libsoup3
optdepend = gst-plugins-base: WebKit media playback
optdepend = gst-plugins-good: WebKit media playback
optdepend = gst-libav: WebKit media codecs
EOF
cat > "$PKG/.BUILDINFO" <<EOF
format = 2
pkgname = netline
pkgbase = netline
pkgver = $VERSION-$PKGREL
pkgarch = x86_64
packager = Veyrion
builddate = $(date +%s)
EOF
# .MTREE: gzip-compressed mtree of the payload (pacman format).
(cd "$PKG" && bsdtar -c --format mtree \
  --options '!all,use-set,type,uid,gid,mode,time,size,md5,sha256,link' \
  .PKGINFO .BUILDINFO usr | gzip -c > .MTREE)
bsdtar --uid 0 --gid 0 --uname root --gname root -C "$PKG" -cf - .PKGINFO .BUILDINFO .MTREE usr \
  | zstd -q -19 -o "$OUT/netline-$VERSION-$PKGREL-x86_64.pkg.tar.zst" -f
echo "arch:   $OUT/netline-$VERSION-$PKGREL-x86_64.pkg.tar.zst"

# --- .deb -----------------------------------------------------------------
DEB="$WORK/deb"
cp -r --preserve=mode,timestamps "$STAGE" "$DEB"
mkdir -p "$DEB/DEBIAN"
chmod 755 "$DEB/DEBIAN"
cp "$ROOT/packaging/deb/control" "$DEB/DEBIAN/control"
sed -i "s/^Version:.*/Version: $VERSION-$PKGREL/" "$DEB/DEBIAN/control"
dpkg-deb --build --root-owner-group "$DEB" \
  "$OUT/netline_${VERSION}-${PKGREL}_amd64.deb" >/dev/null
echo "deb:    $OUT/netline_${VERSION}-${PKGREL}_amd64.deb"

# --- .rpm -----------------------------------------------------------------
if command -v rpmbuild >/dev/null; then
  mkdir -p "$WORK/rpmbuild"/{BUILD,RPMS,SOURCES,SPECS,SRPMS}
  cp "$OUT/netline-$VERSION-linux-x86_64.tar.gz" "$WORK/rpmbuild/SOURCES/"
  rpmbuild -bb --define "_topdir $WORK/rpmbuild" \
    "$ROOT/packaging/rpm/netline.spec" >/dev/null
  cp "$WORK"/rpmbuild/RPMS/x86_64/netline-*.rpm "$OUT/"
  echo "rpm:    $(ls "$OUT"/netline-*.rpm)"
else
  echo "rpm:    SKIPPED (rpmbuild not found)" >&2
fi

echo "--- outputs ---"
ls -la "$OUT"
sha256sum "$OUT"/*
