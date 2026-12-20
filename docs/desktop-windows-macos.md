# Netline on Windows and macOS — engine verdict, CI, and honest limits

Prepared 2026-12-20, updated same day with Ahmed's final platform decision:
build everything except iPhone/iOS (fully excluded — no iOS code, workflow,
or mention as a target anywhere). Android + Linux (all packages except Snap)
+ Windows .exe + macOS .dmg, all via GitHub Releases on `v*` tags. The
no-Chromium rule is per-platform: use a non-Chromium engine where feasible;
where practically impossible (Windows), use the available engine and declare
it honestly instead of blocking the build. Scope of this work: research + CI
workflows + packaging + native engine channel code under `packaging/`. No
Android/Linux code, `pubspec.yaml`, README, or `build-apk.yml` was changed.

Current state of the repo when this was written:

- Android: GeckoView (real browser). Linux: custom GTK3 + WebKitGTK 4.1
  runner (`linux/runner/netline_engine.cc`) behind the Dart method channel
  `netline/desktop_engine` (`lib/desktop/engine.dart`), entrypoint
  `lib/desktop_main.dart`.
- There is no committed `windows/` or `macos/` folder yet. Both workflows
  generate that scaffolding in CI (in a temp project, copying only the one
  platform folder) so `lib/`, `pubspec.yaml`, and the Android/Linux runners
  are never touched by `flutter create`, then splice in the native engine
  channel code from `packaging/` via `inject.py` (which fails CI loudly if
  the Flutter template anchors move). Committing `windows/`+`macos/` with
  the engine code in-tree is the cleaner long-term home; the inject route
  exists only because this task may not create those folders.

## Windows: no viable non-Chromium engine — WebView2 used, disclosed

Ahmed's rule: no Chromium where a non-Chromium engine is feasible; on
Windows it is not, so WebView2 is used and declared everywhere (this doc,
workflow header, installer README, release notes, README wording below).
Studied options, with sources:

| Option | Engine | Verdict |
|---|---|---|
| WebView2 | Chromium (Microsoft Edge) | **Used on Windows, disclosed.** Microsoft's own docs: "The `WebView2` control embeds web content in a WinUI 3 application using the Microsoft Edge (Chromium) rendering engine." [1] Every Flutter Windows webview package uses it too (e.g. `webview_all`, `desktop_webview_window` list Windows = WebView2). [2][3] |
| CEF (Chromium Embedded Framework) | Chromium | Not used; WebView2 is the maintained system route. |
| Gecko embedding (libxul/XPCOM, XULRunner) | Gecko | **Dead.** GeckoView, Mozilla's supported embedding product, is Android-only. Desktop embedding via XULRunner was abandoned; the desktop web runtime was removed in Firefox 48, and `firefox --app` is undocumented/unsupported. There is no maintained embeddable Gecko SDK for Windows; using Gecko on desktop means forking/living inside the Firefox tree with no stable embedding API. [4][5][6] |
| WebKit Windows port (WinCairo lineage) | WebKit | **Not shippable as a browser.** The port is alive upstream (build bots, JSC JIT tiers, libpas ported, moved Cairo→Skia CPU rendering), but its own maintainer frames the goal as making it "a viable (and attractive) technology choice" in the future; production use is essentially Playwright/Bun, not browsers, and there is no embeddable SDK, no stable embedding API, and no content-filter/download/permission layer to build Netline's shield on. WebKitGTK specifically does not support Windows. [7][8][9] |
| Ultralight | WebKit fork, proprietary renderer | **Not a browser engine for this.** Built for HTML UIs in games/apps, not general web browsing; proprietary licensing (free tier capped: no JS JIT, no media playback, 60 FPS cap; Indie $395/title, Pro $4,500/title). [10] |
| Sciter | Proprietary HTML/CSS/JS UI engine | **Not a browser engine.** Embeddable UI engine for app interfaces; it does not aim at full web-platform compatibility for arbitrary sites. SDK under BSD 3-Clause per its repo, engine itself proprietary. [11] |
| Ladybird (LibWeb) | Independent, BSD 2-Clause | **No Windows build.** First alpha 2026-11-23 is macOS (Apple Silicon) + Linux only; Windows is a later, unscheduled stage, and the alpha carries no security guarantee. [12][13] |
| Servo | Independent, embeddable (Rust) | **Not production-ready as a browser engine.** Aimed at embedding and progressing under Linux Foundation Europe, but it has never become an everyday desktop browser; adopting it now means building Netline's whole browser layer on a pre-1.0 engine. Revisit later. [12] |

### What is implemented (CI)

- `packaging/windows/netline_engine_win.cpp` implements the full
  `netline/desktop_engine` channel on WebView2: one controller per tab
  (child of the Flutter view, geometry-synced from Dart's `setBounds`,
  DPI-scaled), navigation/history/title events, shield domain blocking via
  `WebResourceRequested` (403 response + `blocked` event), new-window →
  `newTab`, permissions denied by default, downloads to the default folder
  with `download` events, TLS-error events with per-host allow, zoom,
  find (1/0 — `window.find` has no total count), JS evaluation, DevTools,
  print UI and clear-data where the runtime supports them (honest
  `PlatformException` otherwise), and proxy via `--proxy-server` browser
  argument (environment is recreated on proxy change, preserving tab URLs;
  kill switch cancels navigation while no proxy is set). Fullscreen toggle
  is not implemented on Windows and returns an error rather than faking it.
- `.github/workflows/build-windows.yml` (windows-latest): Flutter 3.50.1
  (same pin as `build-apk.yml`), generates `windows/` in CI, stages the
  pinned Microsoft.Web.WebView2 NuGet SDK 1.0.2592.51, runs
  `packaging/windows/inject.py`, builds
  `flutter build windows --release -t lib/desktop_main.dart`, then produces:
  - `Netline-v<version>-windows-x64-setup.exe` — Inno Setup 6 installer
    (`packaging/windows/netline.iss`). GitHub-hosted Windows runners ship
    Inno Setup with `iscc` on PATH; the workflow falls back to Chocolatey.
    Inno Setup is free, including commercially (since 6.5 commercial users
    are asked, not required, to buy a licence). [14]
  - `Netline-v<version>-windows-x64-portable.zip` — Release folder zipped.
  Both contain `README-WINDOWS.txt` with the Chromium disclosure. Manual
  runs upload artifacts; `v*` tag runs also upload both files to the
  GitHub Release.
- Runtime requirement: the Evergreen WebView2 Runtime must exist on the
  user's machine (preinstalled on Windows 11 and most Windows 10). If it is
  missing, the engine surfaces a `loadFailed` event telling the user to
  install Microsoft's Evergreen bootstrapper. Bundling a fixed-version
  runtime (~250 MB+) was not done.
- The installer is unsigned, so Windows SmartScreen will warn
  ("Windows protected your PC" → More info → Run anyway). Removing that
  needs a paid code-signing certificate; Ahmed's decision, not wired up.
- The falcon icon ships on Windows too: `packaging/windows/inject.py`
  decodes `app_icon.ico.b64` (multi-size 16–256px ICO, base64 because the
  source upload route is text-only) over the generated runner's default
  `app_icon.ico` before the build, and the `.iss` points `SetupIconFile`
  at it, so neither the exe nor the installer carries Flutter's default
  icon. The same applies on macOS, where `packaging/macos/inject.py`
  decodes the 1024px falcon PNG and resizes it with `sips` into every
  `AppIcon.appiconset` size (16–1024px).

Only CI on a Windows runner and a real Windows machine can verify: the C++
compiles against the pinned SDK, the inject anchors match Flutter 3.50.1's
template, WebView2 child-window geometry/focus behaves over the Flutter
view, and the installer installs/uninstalls cleanly. None of that was
runnable from this Linux workspace (no Flutter/Windows toolchain here);
the inject script itself was fixture-tested locally.

## macOS: WKWebView (WebKit) — channel implemented

macOS is the opposite situation: the system engine, **WKWebView (WebKit)**,
is not Chromium, is maintained by Apple, and is what every Flutter macOS
webview implementation uses. [2][3] No licence or fee is needed to use it.

How it is integrated, mirroring the Linux design
(`packaging/macos/NetlineEngine.swift`, spliced into the generated runner
by `packaging/macos/inject.py`):

- The existing `netline/desktop_engine` method channel is implemented in
  Swift/AppKit, registered on the `FlutterViewController`'s binary
  messenger — the same contract `lib/desktop/engine.dart` already speaks
  (`createTab`, `loadUrl`, `setBounds`, `setShield`, `setProxy`, events
  back as `event` calls, …).
- One `WKWebView` per tab, added as a subview of the Flutter view and kept on
  the rectangle Dart reports via `setBounds` (geometry sync, exactly like the
  GTK `GtkFixed` approach on Linux). Flutter platform views (`AppKitView`)
  are the alternative, but the channel + geometry-sync route reuses the
  existing Dart code unchanged, so it is the recommended route.
- Shield: `WKContentRuleList` (compiled from the same domain blocklist) via
  `WKUserContentController` — the direct analogue of Linux's
  `WebKitUserContentFilter`.
- Proxy: `WKWebsiteDataStore.proxyConfigurations` (macOS 14+) for the
  SOCKS5/Xray route; older macOS has no per-webview proxy API — name that
  limit when implementing.
- Entitlements: the App Sandbox needs `com.apple.security.network.client`
  for pages to load; the CI workflow already adds it to the generated
  entitlements. Downloads/file choosers need the user-selected-file
  entitlement. [3]

Known macOS limits, named honestly: find reports 1/0 (WKWebView has no
total-count API); the Web Inspector has no public WKWebView API, so
`showInspector` returns an error instead of faking it; per-webview proxy
needs macOS 14+ (`proxyConfigurations`), older macOS gets no proxy (kill
switch still blocks navigation). `.github/workflows/build-macos.yml`
(macos-latest) builds `flutter build macos --release -t
lib/desktop_main.dart` with `CODE_SIGNING_ALLOWED=NO`, reports the real
signature state via `codesign`, and packages the `.app` into
`Netline-v<version>-macos-unsigned.dmg` via `hdiutil`
(`packaging/macos/make-dmg.sh`, with an `/Applications` symlink and
`README-UNSIGNED.txt` inside). Manual runs upload the artifact; `v*` tag
runs also upload it to the GitHub Release. Only CI on a macOS runner and a
real Mac can verify: the Swift compiles, the inject anchors match Flutter
3.50.1's template, WKWebView geometry/focus over the Flutter view, and
Gatekeeper behaviour of the unsigned `.dmg`. None of that was runnable
from this Linux workspace; the inject script was fixture-tested locally.

### Signing, notarization, Gatekeeper — Ahmed's steps

- The `.dmg`/`.app` from CI is **unsigned and not notarized**. There is no
  way around this for free: a Developer ID certificate and notarization
  require a paid **Apple Developer Program membership, $99/year** (local
  equivalent where applicable). Signing alone is not enough — an app signed
  but not notarized is blocked the same way. [15][16]
- What users see meanwhile: Gatekeeper says the app "could not verify" /
  "cannot be opened because the developer cannot be verified". Since macOS
  Sequoia, Control-click → Open no longer bypasses this; the user must try
  to open the app once, then go to **System Settings → Privacy & Security →
  Open Anyway** and confirm with their password. On Sonoma and earlier,
  right-click → Open still works. [15][16]
- If Ahmed buys the membership later: create a Developer ID Application
  certificate (Account Holder only), add hardened runtime, sign in CI with
  the certificate stored as a GitHub secret, submit with
  `xcrun notarytool`, staple the ticket (`xcrun stapler staple`), then the
  app opens with the normal first-launch dialog. [15][16] None of that is
  wired up now, and no secrets should be added until he decides.

## Exact README wording (for the coordinator to paste)

English:

> **Windows:** Netline for Windows uses WebView2 — which is Chromium (the
> Microsoft Edge engine). This is the one exception to Netline's
> no-Chromium rule, made openly: there is no maintained embeddable
> non-Chromium engine for Windows (Mozilla's GeckoView is Android-only and
> desktop Gecko embedding was discontinued), so the choice was WebView2 or
> no Windows version. Android uses GeckoView, Linux WebKitGTK, and macOS
> WKWebView. Requires the Microsoft Edge WebView2 Runtime (preinstalled on
> Windows 11 and most Windows 10). The installer is unsigned, so
> SmartScreen may warn on first run (More info → Run anyway).
>
> **macOS:** Netline for macOS uses WKWebView (Apple's WebKit, not
> Chromium). The build is unsigned and not notarized because signing and
> notarization require a paid Apple Developer Program membership
> ($99/year). macOS Gatekeeper will therefore warn on first open: try to
> open the app once, then go to System Settings → Privacy & Security and
> click "Open Anyway" (on macOS Sonoma and earlier, right-click the app
> and choose Open). Only do this for builds downloaded from the official
> Netline release page.

Arabic:

> **ويندوز:** نسخة Netline لويندوز تستخدم WebView2 — وهو Chromium (محرك
> Microsoft Edge). هذا هو الاستثناء الوحيد من قاعدة Netline «بدون
> Chromium»، وهو معلن بوضوح: لا يوجد محرك غير Chromium قابل للتضمين
> ومُصان لويندوز (GeckoView من Mozilla خاص بأندرويد فقط، وتضمين Gecko
> لسطح المكتب توقف منذ سنوات)، فكان الخيار WebView2 أو لا نسخة ويندوز
> أصلًا. أندرويد يستخدم GeckoView، ولينكس WebKitGTK، وماك WKWebView.
> تتطلب النسخة وجود Microsoft Edge WebView2 Runtime (موجود مسبقًا في
> Windows 11 ومعظم أجهزة Windows 10). المثبّت غير موقّع، فقد يحذّر
> SmartScreen عند أول تشغيل (More info ← Run anyway).
>
> **ماك:** نسخة Netline لماك تستخدم WKWebView (محرك WebKit من Apple،
> وليس Chromium). البناء غير موقّع وغير موثّق (Notarized) لأن التوقيع
> والتوثيق يتطلبان عضوية مدفوعة في Apple Developer Program ‏(99 دولارًا
> سنويًا). لذلك سيحذّر Gatekeeper عند أول فتح: جرّب فتح التطبيق مرة، ثم
> اذهب إلى System Settings ← Privacy & Security واضغط «Open Anyway»
> (وعلى macOS Sonoma وما قبله: انقر بالزر الأيمن على التطبيق واختر
> Open). لا تفعل ذلك إلا مع نسخ حمّلتها من صفحة إصدارات Netline الرسمية.

## Sources

1. Microsoft Learn, WebView2 in WinUI 3 — "using the Microsoft Edge
   (Chromium) rendering engine":
   https://learn.microsoft.com/en-us/windows/apps/develop/ui/controls/webview2
2. pub.dev, webview_all 0.9.3 (Windows = WebView2, macOS = WKWebView,
   Linux = WebKitGTK): https://pub.dev/packages/webview_all/versions/0.9.3
3. pub.dev, desktop_webview_window (Windows = WebView2, macOS = WKWebView,
   sandbox entitlements): https://pub.dev/packages/desktop_webview_window
4. Mozilla Wiki, GeckoView project goals (Android library):
   https://wiki.mozilla.org/index.php?title=Mobile/Projects/GeckoView&oldid=676436
5. Mozilla Bugzilla 1238079, desktop web runtime removed (Firefox 48):
   https://bugzilla.mozilla.org/show_bug.cgi?id=1238079
6. "Why Gecko Is the Hard One" — no official desktop embed equivalent;
   GeckoView is Android-only:
   https://astrohacker.com/blog/2026-07-12-why-gecko-is-the-hard-one
7. Ian Grunert, WebKit Windows Port Update, November 2025:
   https://iangrunert.com/2025/11/06/webkit-windows-port-update-november-2025
8. Hacker News discussion of the Windows port (Playwright/Bun main users,
   "not a lot of production use"):
   https://news.ycombinator.com/item?id=46048079
9. GNOME Discourse, WebKitGTK does not support Windows:
   https://discourse.gnome.org/t/webview-for-gtk4-cross-platform-lin-win-mac-cef-or-webkit/28611
10. Ultralight pricing/licence (free-tier limits, Indie $395, Pro $4,500):
    https://ultralig.ht/pricing
11. Sciter review/licence (embeddable UI engine, SDK BSD 3-Clause):
    https://www.itechguides.com/products/sciter/
12. Ladybird alpha (macOS/Linux only, Windows later; Servo status):
    https://news.sulat.com/2026/11/24/ladybird-browser/
13. Ladybird alpha limits (no Windows, no security guarantee):
    https://flaviocopes.com/ladybird/
14. Flet docs, packaging for Windows (Inno Setup free/commercial terms,
    `iscc` on GitHub-hosted Windows runners):
    https://flet.dev/docs/publish/windows/
15. Apple Developer Program $99/year, Developer ID + notarization,
    Gatekeeper/Open Anyway since Sequoia:
    https://flaviocopes.com/apple-developer-free-vs-paid/
16. macOS "Open Anyway" mechanics, signing alone insufficient:
    https://flaviocopes.com/macos-open-anyway/
