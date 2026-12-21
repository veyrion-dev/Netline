<p align="center">
  <img src="docs/icon.png" alt="Netline icon" width="128" height="128">
</p>

<h1 align="center">Netline</h1>

<p align="center">
  A private browser — Android on Mozilla's <b>GeckoView</b> engine — no Chromium, no WebView —
  with Brave-style ad &amp; tracker blocking built in and on from the first launch.
</p>

<p align="center">
  <a href="https://github.com/veyrion-dev/Netline/releases/latest">Download the latest APK</a>
  · arm64-v8a · Android 8.0+ · Arabic (RTL) &amp; English (LTR)
</p>

---

## What Netline is

Netline is a personal Android browser that takes Brave's feature set as its model —
automatic shields, per-site protection controls, private search, reader mode,
playlist, sync, an AI assistant — and rebuilds it on a completely different engine.

**Why GeckoView and not Chromium?** Android's built-in WebView and every Chromium-based
browser share Google's engine, its update cadence, and its limits: no real extensions,
weak content blocking, and tracking protections that stop where the engine vendor wants
them to stop. GeckoView is the embeddable form of Mozilla's Gecko engine (the same engine
family as Firefox for Android). It brings genuine Enhanced Tracking Protection, real
WebExtension support, and per-context isolation — at the cost of shipping the whole
engine inside the APK, which is why the download is large (see *Install* below).

The interface is Flutter with an iOS-style structural-glass design (glass only on floating
chrome, spring motion, a no-blur fallback), a Brave-like home screen — top search/address
bar with shield and search-engine icons, a translucent "Privacy statistics" card, a
full-screen wallpaper you can change, and a simple bottom bar — in Netline's own identity:
deep navy, teal, and gold, with a golden falcon as its mark. No Brave assets are used.

## The Shield: automatic ad & tracker blocking

Blocking is on from the first launch, in three layers:

1. **Gecko Enhanced Tracking Protection (strict)** — the engine itself blocks known
   trackers, cryptominers, fingerprinters, and cross-site tracking cookies.
2. **Bundled WebExtension filter engine** — EasyList and EasyPrivacy rules bundled with
   the app and auto-updating, matching network requests the way a desktop ad blocker does.
3. **Cosmetic filtering** — leftover ad placeholders and cookie-consent banners are hidden
   in the page, so layouts don't keep empty holes where ads were.

Around that core:

- A **per-site shield panel**: how much was blocked on this site, an **aggressive mode**
  for stubborn sites, a one-tap "disable protection for this site" when a page breaks,
  and per-site cookie and script controls.
- **Fingerprint protection**, third-party cookie blocking/partitioning, **HTTPS upgrade**,
  **tracking-parameter stripping** from links, and **Global Privacy Control**.
- **Encrypted DNS (DoH)** and **WebRTC leak protection**.
- An optional **strict fingerprint-resistance mode** for maximum uniformity.
- **Per-site data shredding** — wipe everything a site stored, manually or automatically
  when its tab closes.
- Home-screen **privacy statistics**: ads/trackers blocked (a real counter from your own
  browsing, starting at zero), plus estimated data saved and estimated time saved,
  clearly labelled as estimates.

## Features

1. **Real Firefox add-ons** — install extensions from Mozilla Add-ons (AMO) or from an
   `.xpi` file; list, enable, disable, and remove them.
2. **Reader mode + on-device page translation** — clean article view and Firefox
   Translations (Bergamot) page translation; language models download once, then
   translation works offline on the device.
3. **Offline media playlist** — save media for offline playback with background video,
   picture-in-picture, and notification / lock-screen controls as far as Android allows.
4. **AI assistant** — summarize a page or ask questions about it. An optional keyless
   Pollinations Classic mode is available with clear rate-limit disclosure, plus free API
   keys **you** enter yourself (Groq, Gemini, OpenRouter, Cloudflare Workers AI,
   SambaNova) with automatic failover when a provider's quota is exhausted. Keys are
   encrypted on-device and sent only to their own provider.
5. **Encrypted sync** — end-to-end encrypted export/import, guided setup for **your own**
   WebDAV endpoint, and encrypted send/receive-tab payloads (pairing code, QR/copy, or a
   WebDAV inbox file). There is no Netline account or sync server.
6. **Encrypted password manager** — AES-GCM with an Android Keystore key, biometric
   unlock, in-browser autofill, and a system-wide Android AutofillService whose datasets
   require biometric/device-credential authentication before values are released.
7. **Containers / profiles** — separate browsing identities isolated by Gecko context.
8. **Per-site shred** — manual or automatic-on-tab-close data wiping (see Shield above).
9. **Encrypted DNS + WebRTC protection** — DoH resolver choice and leak prevention.
10. **Strict fingerprint resistance** — optional maximum-hardening mode.
11. **Advanced download manager** — pause, resume, live speed and progress.
12. **Tab groups, tab search, recently closed tabs.**
13. **Forced dark mode for websites** and **per-site desktop mode**.
14. **Userscripts, custom CSS, and an element zapper** to remove page elements by tapping.
15. **Home privacy statistics** — blocked count, estimated data saved, estimated time saved.

Plus the everyday browser core: tabs with truly isolated private mode, bookmarks, history,
pinned sites, a switchable search engine (Brave Search by default, plus DuckDuckGo,
Google, Bing, and Startpage — pick in Settings or from the badge in the home search
bar; your choice is saved), set-as-default-browser support,
device-language detection at first launch with correct LTR/RTL, and a Settings language
option (Auto / Arabic / English) that applies immediately and persists.

### New in v1.1.0

- **Picture-in-picture video** while browsing or leaving the app, plus playlist PiP.
- **QR scanner** for links, VPN config import, and encrypted tab payloads; **voice search**
  through the device speech recognizer.
- **Save page offline** as a PDF snapshot, **print / save PDF**, and a built-in PDF viewer;
  **full-page screenshots** saved to Downloads.
- **Import bookmarks and passwords** from Chrome/Firefox HTML, CSV, and JSON exports.
  Passwords merge into the encrypted vault and are never shown in previews or logs.
- **Split screen** with two live tabs and a draggable divider, optional **vertical side
  tabs**, and **swipe gestures** (edge swipe switches tabs; swipe down on the address bar
  reloads).
- **Add site to home screen** as a pinned shortcut that opens in minimal app mode. This is
  honestly a shortcut/app-mode, not a full Play-style PWA install, which Android +
  GeckoView do not provide here.
- **Per-site permissions manager** (camera, microphone, location, notifications, autoplay)
  with saved allow/deny/ask decisions, and **autoplay blocking** adjustable per site.
- **Downloadable media detection**: direct media files can be downloaded; HLS/DASH stream
  manifests are labelled not directly downloadable. No DRM bypass.
- **Data-saver mode**: lite defers media and lazy-loads/smaller-images; strict blocks
  images, media, and fonts. Blocked/deferred counts and estimated saved bytes are shown.
- **Font scaling and text reflow**, **sleeping inactive tabs**, and **session restore**
  after a sudden close using Gecko session state where available.

### Disposable temp mail

A built-in throwaway inbox powered by [mail.tm](https://mail.tm): one-tap address
creation, copy address, an auto-refreshing inbox, message reading with verification/OTP
codes highlighted and copyable, mailbox deletion, and an encrypted history of previous
addresses. It is receive-only, has **no quota from Netline's side**, and politely waits
and retries if the provider's own free rate limit is hit.

### V2Ray / Xray proxy client

A built-in tunnel client for servers **you** provide:

- Import `vmess://`, `vless://`, `trojan://`, and `ss://` links by pasting or from a file
  (including QR scan), or enter a server fully by hand.
- Edit every field: address, port, UUID/password, transport (WebSocket / TCP / gRPC),
  path, Host, TLS, and the **SNI value, freely editable** as its own field, plus
  `allowInsecure` for servers whose certificate doesn't match the SNI you set.
- Two modes: **browser-only** (traffic from Netline routed through a local SOCKS5 inbound,
  with a kill switch that stops browsing rather than leaking if the tunnel drops) and
  **device-wide** (Android `VpnService` with Xray consuming the TUN interface directly).
- Big connect toggle, connection status, a secret-scrubbed log, TCP ping, and DNS choice.
- Server configurations are stored encrypted on-device. **No servers or share links are
  bundled**, there is no free-server list, no payload generator, and no host checker —
  you bring your own server, and whether it accepts your configuration is up to that server.

## Privacy

- **No ads, no analytics, no tracking** in Netline itself — of any form.
- AI API keys, password-vault contents, temp-mail tokens, and VPN server configurations
  are encrypted on the device (Android Keystore) and are never sent anywhere except,
  for AI keys, to the provider you chose.
- Sync is an encrypted file you move yourself or store on your own WebDAV.
- The VPN client ships empty: no bundled servers, no bundled configurations.

## Install

Download `Netline-v<version>-arm64.apk` from
[Releases](https://github.com/veyrion-dev/Netline/releases) and install it directly
(you may need to allow installation from your browser/files app).

- **arm64-v8a only** — the APK is built for 64-bit ARM phones, which covers essentially
  every Android phone sold in the last decade. There is no 32-bit or x86 build.
- **Android 8.0 (API 26) or newer.**
- **Size ≈ 126 MB.** That is the honest cost of the design: the complete Gecko engine
  and the Xray core ship inside the app instead of borrowing the system WebView.

## Updates

Netline updates itself from GitHub Releases using **ApkDiffPatch delta patches**: the
update-manifest URL is embedded in the app (you never paste a link), new versions are
downloaded as a small patch against your installed APK, the reconstructed APK is verified
byte-for-byte (hash, package, version, signing certificate), and any mismatch or failure
falls back to downloading the full APK. v1.1.0 ships with a delta patch from the published v1.0.0 APK; the full APK is always
available as fallback.

## Desktop (Linux / Windows / macOS)

Netline also builds for desktop from the same Flutter code (`lib/desktop_main.dart`):
top tabs with optional vertical side tabs, top toolbar/address bar, keyboard shortcuts
(Ctrl+T/W/L/Tab/F/R, zoom, F11 fullscreen), mouse context menus, responsive window sizes,
shield blocking, bookmarks/history, an encrypted password vault, and a V2Ray/Xray client
(your own servers only, nothing bundled). There is **no iPhone/iOS version** and no Snap
package. All desktop packages are GitHub Release assets only — nothing is published to
AUR, Flathub, or any external repository.

### Linux (x86_64) — WebKitGTK, not Chromium

The Linux build embeds **WebKitGTK 4.1** in a custom GTK3 runner (Flutter has no Linux
PlatformView, so the runner composes the Flutter view and the WebKit view with geometry
sync). Shield blocking uses WebKit content filters / policy decisions with a bundled
domain blocklist plus cosmetic rules — honestly weaker than Android's full EasyList
engine, and Firefox extensions do not run on Linux.

Install options, all from the [Releases](https://github.com/veyrion-dev/Netline/releases)
page:

- **Arch / CachyOS (primary):** `netline-1.1.0-1-x86_64.pkg.tar.zst` —
  `sudo pacman -U netline-1.1.0-1-x86_64.pkg.tar.zst`, or build it yourself from the
  official `packaging/arch/PKGBUILD` in this repo with `makepkg -si`. System
  dependencies (webkit2gtk-4.1, gtk3, …) are declared in the package and installed by
  pacman; you get a menu icon and clean uninstall.
- **Debian/Ubuntu:** `netline_1.1.0-1_amd64.deb` — `sudo apt install ./netline_1.1.0-1_amd64.deb`.
- **Fedora/RHEL:** `netline-1.1.0-1.x86_64.rpm` — `sudo dnf install ./netline-1.1.0-1.x86_64.rpm`.
- **Flatpak bundle:** `netline-1.1.0-x86_64.flatpak` —
  `flatpak install --user ./netline-1.1.0-x86_64.flatpak` (needs the GNOME runtime from
  Flathub; the bundle itself is only on GitHub).
- **AppImage (portable):** `Netline-linux-x86_64.AppImage` — `chmod +x` and run; no
  installation, but WebKitGTK/GTK system libraries must already exist on the machine.
- **Portable tarball:** `netline-1.1.0-linux-x86_64.tar.gz` — extract and run `./netline`.

Difference: native packages (Arch/deb/rpm) integrate with your system (menu icon,
dependencies, updates via your package manager); AppImage/tar.gz are portable and
self-contained-ish but rely on system WebKitGTK/GTK libraries being present.

**Temp mail on Linux/public builds needs your own provider key.** Unlike the personal
Android build, the desktop build ships with **no embedded temp-mail API or shared
account**: the feature stays disabled until you enter your own provider credentials in
Settings (stored encrypted locally, with an Arabic/English guide to getting a key).
This protects the free service from abuse once the build is public — a shared embedded
key would be extracted and hammered until the provider shut it down for everyone.

### Windows

**Windows:** Netline for Windows uses WebView2 — which is Chromium (the
Microsoft Edge engine). This is the one exception to Netline's
no-Chromium rule, made openly: there is no maintained embeddable
non-Chromium engine for Windows (Mozilla's GeckoView is Android-only and
desktop Gecko embedding was discontinued), so the choice was WebView2 or
no Windows version. Android uses GeckoView, Linux WebKitGTK, and macOS
WKWebView. Requires the Microsoft Edge WebView2 Runtime (preinstalled on
Windows 11 and most Windows 10). The installer is unsigned, so
SmartScreen may warn on first run (More info → Run anyway).

Windows assets are built by GitHub Actions (`build-windows.yml`): an Inno Setup
installer `Netline-v<version>-windows-x64-setup.exe` and a portable
`Netline-v<version>-windows-x64-portable.zip`.

### macOS

**macOS:** Netline for macOS uses WKWebView (Apple's WebKit, not
Chromium). The build is unsigned and not notarized because signing and
notarization require a paid Apple Developer Program membership
($99/year). macOS Gatekeeper will therefore warn on first open: try to
open the app once, then go to System Settings → Privacy & Security and
click "Open Anyway" (on macOS Sonoma and earlier, right-click the app
and choose Open). Only do this for builds downloaded from the official
Netline release page.

The macOS asset `Netline-v<version>-macos-unsigned.dmg` is built by GitHub Actions
(`build-macos.yml`, unsigned). See `docs/desktop-windows-macos.md` for the full engine
study, CI details, and honest limits.

**ويندوز:** نسخة Netline لويندوز تستخدم WebView2 — وهو Chromium (محرك
Microsoft Edge). هذا هو الاستثناء الوحيد من قاعدة Netline «بدون
Chromium»، وهو معلن بوضوح: لا يوجد محرك غير Chromium قابل للتضمين
ومُصان لويندوز (GeckoView من Mozilla خاص بأندرويد فقط، وتضمين Gecko
لسطح المكتب توقف منذ سنوات)، فكان الخيار WebView2 أو لا نسخة ويندوز
أصلًا. أندرويد يستخدم GeckoView، ولينكس WebKitGTK، وماك WKWebView.
تتطلب النسخة وجود Microsoft Edge WebView2 Runtime (موجود مسبقًا في
Windows 11 ومعظم أجهزة Windows 10). المثبّت غير موقّع، فقد يحذّر
SmartScreen عند أول تشغيل (More info ← Run anyway).

**ماك:** نسخة Netline لماك تستخدم WKWebView (محرك WebKit من Apple،
وليس Chromium). البناء غير موقّع وغير موثّق (Notarized) لأن التوقيع
والتوثيق يتطلبان عضوية مدفوعة في Apple Developer Program ‏(99 دولارًا
سنويًا). لذلك سيحذّر Gatekeeper عند أول فتح: جرّب فتح التطبيق مرة، ثم
اذهب إلى System Settings ← Privacy & Security واضغط «Open Anyway»
(وعلى macOS Sonoma وما قبله: انقر بالزر الأيمن على التطبيق واختر
Open). لا تفعل ذلك إلا مع نسخ حمّلتها من صفحة إصدارات Netline الرسمية.

**لينكس:** حزمة Arch الأصلية هي الأساس لـCachyOS ‏(`pacman -U` أو `makepkg -si` من
`packaging/arch/PKGBUILD`)، ومعها deb وrpm وFlatpak وAppImage وtar.gz محمول — كلها
أصول على GitHub فقط، بلا Snap وبلا مستودعات خارجية. البريد المؤقت في نسخة لينكس
معطّل حتى تدخل مفتاح مزوّدك بنفسك في الإعدادات، لحماية الخدمة من الإساءة عند
النشر العام. لا توجد نسخة iPhone/iOS.

## Build from source

Pinned toolchain: Flutter 3.50.1 / Dart 3.14.0, JDK 21, Gradle 9.5.0, AGP 9.3.1,
Kotlin 2.4.20, GeckoView 162.0.20261214154921.

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --release   # produces the arm64-v8a APK
```

Some binary dependencies are not stored in git. The GitHub Actions workflow
(`.github/workflows/build-apk.yml`) fetches them **pinned and hash-verified** before
building: the AndroidLibXrayLite AAR (SHA-256 checked), EasyList/EasyPrivacy, and the
Inter / Tajawal fonts; launcher icons, the default wallpaper, the Gradle
wrapper jar, and `libapkpatch.so` travel as base64 under `ci/` and are decoded and
hash-verified by the workflow. Locally, those files are expected in place
(`android/app/libs/libv2ray.aar`, `android/app/src/main/assets/shield/lists/*.gz`,
`assets/fonts/*.ttf`, `assets/wallpaper_default.jpg`, the `mipmap-*` icons).

Signing uses `android/keystore.properties` when present (never committed). CI signs only
when the `KEYSTORE_BASE64`, `KEYSTORE_PASSWORD`, `KEY_ALIAS`, and `KEY_PASSWORD`
repository secrets exist; tag builds (`v*`) with signing publish a GitHub Release.

## Honest limits

- **YouTube ad blocking has no 100% guarantee** — it is an arms race; Netline blocks as
  strongly as current filter lists allow, and YouTube changes its delivery often.
- **Some DRM-protected video services** and Chrome-optimized sites may not work, or may
  work differently, than in Chromium browsers.
- **PiP and background video** depend on Android, the site player, and GeckoView's
  experimental PiP API; some players may refuse PiP or pause when hidden.
- **Offline pages are PDF snapshots**, not interactive MHTML copies of the live page.
- **Home-screen site shortcuts are app-mode shortcuts**, not full PWA installs.
- **On-device translation** needs a one-time model download per language direction and
  must be verified on the device; it translates pages, not arbitrary typed text.
- **Keyless AI is best-effort**: Pollinations Classic is free and rate-limited, may be
  slow or stop, and must not receive sensitive data. User keys remain the reliable route.
- **Sync has no ready-made Netline account** — guided WebDAV and encrypted payloads are
  the real alternative; your WebDAV provider's quota and availability apply.
- Device-wide VPN mode is implemented but, like any tunnel, its real-world success
  depends on your server and network; test it on your device.
- **Temp mail is receive-only** and depends on mail.tm's free service and rate limits.
- **Sync has no Netline server** — your encrypted file or your WebDAV, by design.
- The APK is large (~126 MB) because the engine ships inside it (see *Install*).

## Licenses & attribution

- **GeckoView / Mozilla Gecko** — MPL 2.0.
- **EasyList / EasyPrivacy** filter lists — dual-licensed GPLv3 (or later) and
  CC BY-SA 3.0 Unported (or later); attribution: The EasyList authors
  (https://easylist.to/).
- **AndroidLibXrayLite** (the v2rayNG core library) — LGPL-3.0; the embedded
  **Xray-core** — MPL 2.0. See `docs/vpn.md` for provenance and the pinned artifact.
- **ApkDiffPatch** (`libapkpatch.so`) — MIT.
- **AndroidX CameraX** — Apache License 2.0.
- **ZXing core** (QR decoding) — Apache License 2.0.
- **Firefox Translations / Bergamot** models are downloaded by GeckoView from Mozilla's
  model registry under their documented MPL-2.0 terms; no model is bundled in the APK.
- **Pollinations Classic** keyless AI is an optional third-party service with its own
  terms and rate limits; Netline sends page/question text only when you use it.
- **Temp mail** is provided by [mail.tm](https://mail.tm); please respect their terms.
- Fonts: Inter and Tajawal, under the SIL Open Font License.

---

## بالعربي باختصار

**Netline** متصفح أندرويد خاص مبني على محرك **GeckoView** بتاع موزيلا (عيلة فايرفوكس)،
**من غير Chromium ومن غير WebView**، وبيقلّد مميزات Brave: منع إعلانات ومتتبّعات تلقائي
من أول تشغيل بثلاث طبقات (حماية Gecko الصارمة + قوائم EasyList/EasyPrivacy بتتحدّث
لوحدها + إخفاء تجميلي للبنرات)، ولوحة درع لكل موقع فيها عدّاد المحجوب والوضع العدواني
والتحكم في الكوكيز والسكربتات لكل موقع.

فيه الميزات كلها: إضافات فايرفوكس حقيقية، وضع قراءة وترجمة، قائمة تشغيل
أوفلاين، مساعد AI بمفاتيحك المجانية المشفّرة على جهازك، مزامنة مشفّرة على WebDAV بتاعك،
مدير كلمات مرور مشفّر ببصمة، حاويات منفصلة، مسح بيانات كل موقع، DNS مشفّر وحماية WebRTC،
مقاومة بصمة صارمة، مدير تنزيلات متقدم، مجموعات تبويبات وبحث فيها، وضع ليلي قسري ووضع
سطح مكتب لكل موقع، سكربتات وCSS مخصص ومزيل عناصر، وإحصائيات خصوصية في الرئيسية.
وفوقهم **إيميل مؤقت** مدمج (mail.tm، استقبال فقط، بلا حد من عندنا) و**عميل V2Ray**
تستورد فيه روابط vmess/vless/trojan/ss بتاعتك وتعدّل كل الحقول بما فيها الـSNI،
بوضعين: للمتصفح بس أو للجهاز كله — من غير أي سيرفرات مدمجة.

الخصوصية: لا إعلانات ولا تتبع ولا تحليلات في التطبيق نفسه، ومفاتيح AI وإعدادات الـVPN
وكلمات المرور مشفّرة على الجهاز. التثبيت من صفحة Releases، نسخة **arm64** بس،
أندرويد 8 أو أحدث، والحجم حوالي **126 ميجا** لأن المحرك كله جوه التطبيق.
التحديثات دلتا صغيرة (ApkDiffPatch) مع رجوع للـAPK الكامل عند أي فشل.

في v1.1.0: صورة داخل صورة، مسح QR وبحث صوتي، حفظ صفحات أوفلاين PDF وعارض PDF،
طباعة ولقطة صفحة كاملة، استيراد مفضلة وكلمات مرور، شاشة مقسومة وتبويبات عمودية
وإيماءات، اختصار موقع للشاشة الرئيسية بوضع تطبيق، أذونات لكل موقع ومنع تشغيل
تلقائي، ترجمة على الجهاز بعد تنزيل النموذج، تنزيل وسائط مباشرة، توفير بيانات،
تكبير خط وإعادة تدفق، إرسال تبويب مشفّر، تنويم تبويبات، استعادة جلسة، فيديو خلفية
مع تحكم إشعار/قفل، ملء تلقائي على مستوى النظام، ذكاء بلا مفتاح اختياري محدود
المعدل مع تبديل تلقائي لمفاتيحك المجانية، ومزامنة WebDAV موجّهة بلا سيرفر من عندنا.

حدود صريحة: منع إعلانات يوتيوب بلا ضمان 100%، بعض فيديوهات DRM قد لا تعمل،
الصفحات الأوفلاين نسخ PDF لا صفحات تفاعلية، اختصار الموقع ليس تثبيت PWA كاملًا،
الترجمة تحتاج تنزيل نموذج مرة واحدة، والذكاء بلا مفتاح خدمة مجانية محدودة قد تتوقف.
