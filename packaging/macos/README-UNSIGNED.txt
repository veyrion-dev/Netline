Netline for macOS — unsigned build
==================================

Engine: WKWebView, Apple's system WebKit — not Chromium. (Windows is the
one Netline platform on a Chromium engine, WebView2, disclosed in its
README; Android is GeckoView, Linux is WebKitGTK.)

This build is unsigned and not notarized, because code signing and
notarization require a paid Apple Developer Program membership
($99/year). macOS Gatekeeper will warn on first open:

  1. Drag Netline.app to Applications.
  2. Try to open it once; dismiss the "could not verify" warning.
  3. Open System Settings -> Privacy & Security, scroll to Security,
     and click "Open Anyway" next to Netline, then confirm.
     (On macOS Sonoma and earlier, right-click / Control-click the app
     and choose Open instead.)

Only do this for a build you downloaded from the official Netline
GitHub release page. Full details: docs/desktop-windows-macos.md.
