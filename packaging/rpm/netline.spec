%global __strip /bin/true
%global debug_package %{nil}
# Flutter engine lib ships inside the package (rpath $ORIGIN/lib).
%global __requires_exclude ^libflutter_linux_gtk\\.so.*$

Name:           netline
Version:        1.1.0
Release:        1%{?dist}
Summary:        Private browser on WebKitGTK with built-in ad/tracker blocking
License:        custom and MPL-2.0
URL:            https://github.com/veyrion-dev/Netline
# Built from the staged release tree by tool/linux/build_packages.sh
# (rpmbuild --define "_stagedir <dir>"); Source0 is the portable tarball
# for a from-release rebuild.
Source0:        netline-%{version}-linux-x86_64.tar.gz
ExclusiveArch:  x86_64
Requires:       gtk3, webkit2gtk4.1, libsoup3
Recommends:     gstreamer1-plugins-base, gstreamer1-plugins-good

%description
Netline is a private desktop browser on WebKitGTK (no Chromium, CEF or
Electron) with a built-in ad/tracker shield, bookmarks/history, an
encrypted password vault, temp mail via a user-configured provider, and
a V2Ray/Xray client (no bundled servers; import your own links).

%prep
%setup -q -n netline-%{version}-linux-x86_64

%build
# Prebuilt Flutter bundle; nothing to compile.

%install
install -dm755 %{buildroot}/usr/lib/netline
cp -r netline lib data xray %{buildroot}/usr/lib/netline/
chmod 755 %{buildroot}/usr/lib/netline/netline %{buildroot}/usr/lib/netline/xray
install -dm755 %{buildroot}/usr/bin
printf '#!/bin/sh\nexec /usr/lib/netline/netline "$@"\n' > %{buildroot}/usr/bin/netline
chmod 755 %{buildroot}/usr/bin/netline
install -Dm644 com.ahmed.netline.desktop \
  %{buildroot}/usr/share/applications/com.ahmed.netline.desktop
install -Dm644 netline.png \
  %{buildroot}/usr/share/icons/hicolor/256x256/apps/netline.png

%files
/usr/bin/netline
/usr/lib/netline/
/usr/share/applications/com.ahmed.netline.desktop
/usr/share/icons/hicolor/256x256/apps/netline.png

%changelog
* Sun Dec 20 2026 Veyrion - 1.1.0-1
- Initial Linux desktop package (WebKitGTK engine).
