# Windows/macOS notes (pointer)

Full research, verdict, CI description, and exact README wording:
`docs/desktop-windows-macos.md`. No iOS anywhere (Ahmed's decision).

Short version: Windows uses WebView2 — Chromium (Microsoft Edge engine),
disclosed everywhere — because no maintained embeddable non-Chromium
engine exists for Windows (GeckoView is Android-only; XULRunner is dead;
the WebKit Windows port has no embeddable SDK). The engine channel is
implemented in `packaging/windows/netline_engine_win.cpp` and spliced
into the CI-generated runner by `packaging/windows/inject.py`;
`.github/workflows/build-windows.yml` produces an Inno Setup installer
+ portable zip, uploaded to the GitHub Release on `v*` tags. macOS uses
WKWebView (WebKit) via `packaging/macos/NetlineEngine.swift` +
`inject.py`; `.github/workflows/build-macos.yml` produces an unsigned
`.dmg` (signing/notarization need a paid Apple Developer Program
membership, $99/year), also released on tags.
