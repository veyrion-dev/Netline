<p align="center">
  <img src="docs/icon.png" alt="Netline icon" width="128" height="128">
</p>

<h1 align="center">Netline</h1>

<p align="center">
  A private Android browser on Mozilla's <b>GeckoView</b> engine — no Chromium, no WebView —
  with Brave-style ad &amp; tracker blocking built in and on from the first launch.
</p>

<p align="center">
  <a href="https://github.com/veyrion-dev/Netline/releases/latest">Download the latest APK</a>
  · arm64-v8a · Android 8.0+ · Arabic (RTL) &amp; English (LTR)
</p>

---

## What Netline is

Netline is a personal Android browser that takes Brave's feature set as its model —
automatic shields, per-site protection controls, private search, reader mode, news,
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
2. **Reader mode + page translation** — clean article view and one-tap translation.
3. **News / RSS home** — a feed section on the home screen; add your own feeds.
4. **Offline media playlist** — save media for offline listening with background playback
   and notification controls (background *video* plays as audio only).
5. **AI assistant** — summarize a page or ask questions about it, using free API keys
   **you** enter yourself (e.g. Groq, Gemini, OpenRouter). Keys are encrypted on-device
   and sent only to their own provider.
6. **Encrypted sync** — end-to-end encrypted export/import, plus sync to **your own**
   WebDAV endpoint. There is no Netline sync server.
7. **Encrypted password manager** — AES-GCM with an Android Keystore key, biometric
   unlock, and in-browser autofill (not the system-wide AutofillService).
8. **Containers / profiles** — separate browsing identities isolated by Gecko context.
9. **Per-site shred** — manual or automatic-on-tab-close data wiping (see Shield above).
10. **Encrypted DNS + WebRTC protection** — DoH resolver choice and leak prevention.
11. **Strict fingerprint resistance** — optional maximum-hardening mode.
12. **Advanced download manager** — pause, resume, live speed and progress.
13. **Tab groups, tab search, recently closed tabs.**
14. **Forced dark mode for websites** and **per-site desktop mode**.
15. **Userscripts, custom CSS, and an element zapper** to remove page elements by tapping.
16. **Home privacy statistics** — blocked count, estimated data saved, estimated time saved.

Plus the everyday browser core: tabs with truly isolated private mode, bookmarks, history,
pinned sites, a switchable private default search engine, set-as-default-browser support,
device-language detection at first launch with correct LTR/RTL, and a Settings language
option (Auto / Arabic / English) that applies immediately and persists.

### Disposable temp mail

A built-in throwaway inbox powered by [mail.tm](https://mail.tm): one-tap address
creation, copy address, an auto-refreshing inbox, message reading with verification/OTP
codes highlighted and copyable, mailbox deletion, and an encrypted history of previous
addresses. It is receive-only, has **no quota from Netline's side**, and politely waits
and retries if the provider's own free rate limit is hit.

### V2Ray / Xray proxy client

A built-in tunnel client for servers **you** provide:

- Import `vmess://`, `vless://`, `trojan://`, and `ss://` links by pasting or from a file
  (QR import is not implemented yet), or enter a server fully by hand.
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
- **Size ≈ 124 MB.** That is the honest cost of the design: the complete Gecko engine
  and the Xray core ship inside the app instead of borrowing the system WebView.

## Updates

Netline updates itself from GitHub Releases using **ApkDiffPatch delta patches**: the
update-manifest URL is embedded in the app (you never paste a link), new versions are
downloaded as a small patch against your installed APK, the reconstructed APK is verified
byte-for-byte (hash, package, version, signing certificate), and any mismatch or failure
falls back to downloading the full APK. The first release is a full APK; delta patches
start with the next version.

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
Inter / IBM Plex Sans Arabic fonts; launcher icons, the default wallpaper, the Gradle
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
- **Playlist background video is audio-only**; the picture does not keep playing
  off-screen.
- **Password autofill works inside Netline**, not as a system-wide autofill service.
- **VPN QR import is not implemented** — paste or file import instead. Device-wide VPN
  mode is implemented but, like any tunnel, its real-world success depends on your
  server and network; test it on your device.
- **Temp mail is receive-only** and depends on mail.tm's free service and rate limits.
- **Sync has no Netline server** — your encrypted file or your WebDAV, by design.
- The APK is large (~124 MB) because the engine ships inside it (see *Install*).

## Licenses & attribution

- **GeckoView / Mozilla Gecko** — MPL 2.0.
- **EasyList / EasyPrivacy** filter lists — dual-licensed GPLv3 (or later) and
  CC BY-SA 3.0 Unported (or later); attribution: The EasyList authors
  (https://easylist.to/).
- **AndroidLibXrayLite** (the v2rayNG core library) — LGPL-3.0; the embedded
  **Xray-core** — MPL 2.0. See `docs/vpn.md` for provenance and the pinned artifact.
- **ApkDiffPatch** (`libapkpatch.so`) — MIT.
- **Temp mail** is provided by [mail.tm](https://mail.tm); please respect their terms.
- Fonts: Inter and IBM Plex Sans Arabic, under the SIL Open Font License.

---

## بالعربي باختصار

**Netline** متصفح أندرويد خاص مبني على محرك **GeckoView** بتاع موزيلا (عيلة فايرفوكس)،
**من غير Chromium ومن غير WebView**، وبيقلّد مميزات Brave: منع إعلانات ومتتبّعات تلقائي
من أول تشغيل بثلاث طبقات (حماية Gecko الصارمة + قوائم EasyList/EasyPrivacy بتتحدّث
لوحدها + إخفاء تجميلي للبنرات)، ولوحة درع لكل موقع فيها عدّاد المحجوب والوضع العدواني
والتحكم في الكوكيز والسكربتات لكل موقع.

فيه الـ16 ميزة كلهم: إضافات فايرفوكس حقيقية، وضع قراءة وترجمة، أخبار RSS، قائمة تشغيل
أوفلاين، مساعد AI بمفاتيحك المجانية المشفّرة على جهازك، مزامنة مشفّرة على WebDAV بتاعك،
مدير كلمات مرور مشفّر ببصمة، حاويات منفصلة، مسح بيانات كل موقع، DNS مشفّر وحماية WebRTC،
مقاومة بصمة صارمة، مدير تنزيلات متقدم، مجموعات تبويبات وبحث فيها، وضع ليلي قسري ووضع
سطح مكتب لكل موقع، سكربتات وCSS مخصص ومزيل عناصر، وإحصائيات خصوصية في الرئيسية.
وفوقهم **إيميل مؤقت** مدمج (mail.tm، استقبال فقط، بلا حد من عندنا) و**عميل V2Ray**
تستورد فيه روابط vmess/vless/trojan/ss بتاعتك وتعدّل كل الحقول بما فيها الـSNI،
بوضعين: للمتصفح بس أو للجهاز كله — من غير أي سيرفرات مدمجة.

الخصوصية: لا إعلانات ولا تتبع ولا تحليلات في التطبيق نفسه، ومفاتيح AI وإعدادات الـVPN
وكلمات المرور مشفّرة على الجهاز. التثبيت من صفحة Releases، نسخة **arm64** بس،
أندرويد 8 أو أحدث، والحجم حوالي **124 ميجا** لأن المحرك كله جوه التطبيق.
التحديثات دلتا صغيرة (ApkDiffPatch) مع رجوع للـAPK الكامل عند أي فشل.

حدود صريحة: منع إعلانات يوتيوب بلا ضمان 100%، بعض فيديوهات DRM قد لا تعمل،
فيديو قائمة التشغيل في الخلفية صوت فقط، الملء التلقائي داخل المتصفح فقط،
واستيراد QR للـVPN غير منفّذ بعد.
