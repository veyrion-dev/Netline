# Netline VPN / V2Ray proxy client — core provenance, contract, integration

Feature: import the user's own vmess:// / vless:// /
trojan:// / ss:// servers (paste / file / manual), encrypted server list,
full manual editing, big connect button, status, scrubbed log, TCP ping,
DNS choice, browser kill switch. **No bundled server or share link, no
free-server list, no payload generator, no host checker** — anywhere.
No credential is ever logged (UUID/link/known-secret scrubbing in both
Dart and Kotlin).

Files owned by this feature:

- `lib/features/vpn_model.dart` — pure model, link parsing, Xray config
  generation, DNS choices, log scrubbing (unit-tested).
- `lib/features/vpn_screen.dart` — `VpnScreen(state)` UI + `netline/vpn`
  channel client + local ar/en strings (`vpnStrings`, mergeable into
  `feature_strings.dart` by the coordinator if desired).
- `android/app/src/main/kotlin/com/ahmed/netline/vpn/` —
  `VpnPlugin.kt`, `NetlineVpnService.kt`, `XrayCore.kt`.
- `android/app/libs/libv2ray.aar` — native core, provenance below.
- `test/vpn_test.dart`, this file.

## Native core: source, version, licence, size (verified 2026-12-20)

- Artifact: **AndroidLibXrayLite** by 2dust (the core library of v2rayNG),
  release **v26.12.11** (latest at verification time; `releases/latest`
  redirected to it).
- Download URL actually fetched:
  `https://github.com/2dust/AndroidLibXrayLite/releases/download/v26.12.11/libv2ray.aar`
- SHA-256 of the downloaded file (recompute before trusting a copy):
  `228e169a49c44a7f49474c8eff900201c035f2e1abe16088dfeeaee491544d20`
- AAR size 61,990,203 bytes (59.1 MiB). Contents: `classes.jar` (13 KB),
  `jni/<abi>/libgojni.so` for armeabi-v7a / **arm64-v8a 34,880,464 bytes
  (33.3 MiB)** / x86 / x86_64, plus `assets/geoip.dat` (16.4 MB),
  `assets/geosite.dat` (11.7 MB), `assets/geoip-only-cn-private.dat`.
  The app's existing Gradle `packaging.jniLibs.excludes` already drops the
  non-arm64 ABIs, so the direct APK grows by the arm64 `.so` (~33 MiB,
  less after compression) plus the geo assets unless excluded (below).
- AAR manifest: package `go.libv2ray.gojni`, `minSdkVersion 24`
  (Netline minSdk 26 — fine). Bundled `proguard.txt` keeps `go.**` and
  `libv2ray.**`.
- Licence: the wrapper repo is **LGPL-3.0** (`LICENSE` at tag v26.12.11
  read directly). The embedded **Xray-core is MPL-2.0** (XTLS/Xray-core
  `LICENSE` read directly). `go.mod` at the tag pins
  `github.com/xtls/xray-core v1.260327.1-0.20261109052709-676eaf66f8f0`,
  Go 1.27, gomobile bind with `-androidapi 24`. Netline is personal-use;
  if it is ever distributed, keep LGPL/MPL notices and offer the library
  source (the upstream repos) as those licences require.
- Updating the core later: download the newer release AAR from the same
  repo, verify its SHA-256 against the release page, replace
  `android/app/libs/libv2ray.aar`, re-run `javap` (below) and update this
  file. Never take the AAR from a mirror or a random Flutter plugin.

### API verified with javap against the real AAR

`classes.jar` extracted from the downloaded AAR, inspected with JDK 21
`javap`. Only these signatures are called:

```java
// libv2ray.Libv2ray (abstract, static natives)
static String checkVersionX()
static void initCoreEnv(String envPath, String key)
static CoreController newCoreController(CoreCallbackHandler handler)
// also present, unused: fetchQuicCertSha256, fetchTlsCertSha256,
// measureOutboundDelay(String,String), reconcileBrowserDialer(String)

// libv2ray.CoreController
boolean getIsRunning()              // Kotlin: controller.isRunning
void startLoop(String configJson, int tunFd) throws Exception
void stopLoop() throws Exception
// also present, unused: measureDelay, queryAllOutboundTrafficStats,
// registerProcessFinder, setCallbackHandler, setIsRunning (deprecated no-op)

// libv2ray.CoreCallbackHandler (interface we implement)
long startup()
long shutdown()
long onEmitStatus(long code, String message)
```

Semantics confirmed from `libv2ray_main.go` at the same tag v26.12.11:
`initCoreEnv(envPath, key)` sets `xray.location.asset/cert` to envPath and
the optional XUDP base key; `startLoop(config, tunFd)` parses the JSON
config, sets env `xray.tun.fd` to tunFd (0 = no TUN) and starts the core;
callbacks fire on start/stop with `onEmitStatus(0, "Started successfully,
running" / "Core stopped")`. The TUN inbound therefore needs no separate
tun2socks binary — Xray itself consumes the VpnService fd (same approach
as v2rayNG's CoreVpnService/CoreConfigManager, read at master 2026-12-20;
their tun inbound template is `{tag:"tun", protocol:"tun",
settings:{name:"xray0", mtu:1500}, sniffing:{...}}`, mirrored here).

## Channel contract

MethodChannel `netline/vpn`, EventChannel `netline/vpn_events`.

- `start {configJson: String, mode: "browser"|"device"}` → status map.
  In device mode this first runs the Android VPN consent flow
  (`VpnService.prepare` + activity result) and fails with
  `vpn_consent_denied` if the user refuses. The config (which contains
  the credential) is passed to the service through an in-memory singleton,
  never through an Intent extra and never to disk.
- `stop {}` → status map (waits until the core actually stops).
- `status {}` → `{running, mode, coreVersion, socksHost, socksPort}`.
- `ping {host, port}` → `{ms, host, port}` — real TCP connect timing,
  direct (not through the tunnel), 5 s timeout, `ping_failed` on error.
- Events: `{type:"status", running, mode, message, ts}`,
  `{type:"log", message, ts}`, `{type:"error", message, ts}`.
  All messages are secret-scrubbed in Kotlin before crossing.

## Modes and routing honesty

- **Browser mode (primary):** Xray opens SOCKS5 on **127.0.0.1:10808**
  (fixed, documented; `kSocksPort`). Dart then sends
  `shieldCommand('setProxy', {enabled:true, host:'127.0.0.1', port:10808,
  proxyDNS:true})`. The shield implements `setProxy` (verified in
  `assets/shield/background.js`: `browser.proxy.onRequest` listener, the
  manifest carries the `proxy` permission, kill switch points at a dead
  port so traffic never fails over to direct). If the shield ever rejects
  the command, the screen shows an explicit partial banner instead of
  pretending traffic is tunnelled.
  Mechanism is documented and known to work on GeckoView:
  `browser.proxy.onRequest` functions on Android/GeckoView while
  `browser.proxy.settings` is unavailable there (ProtonVPN
  proton-vpn-browser-extension issue #31, 2026-12-16 — do not gate on
  `proxy.settings`). There is no GeckoRuntimeSettings proxy API
  (verified against docs/geckoview-api.md), so the extension route is the
  only one.
- **Device mode:** `NetlineVpnService` establishes a real Android VPN
  (172.19.0.1/30 + fdfe:dcba:9876::1/126, routes 0.0.0.0/0 and ::/0 so
  IPv6 cannot leak around it, MTU 1500, `setMetered(false)` on API 29+)
  and hands the fd to Xray's TUN inbound; config carries both `tun` and
  `socks` inbounds. Netline's own package is excluded via
  `addDisallowedApplication` — required, otherwise the core's outbound
  sockets loop into the TUN (v2rayNG does the same). Consequence, stated
  in the UI: other apps go through the TUN, Netline's browser goes
  through the SOCKS+shield route at the same time. Device mode therefore
  also depends on the shield snippet for the browser part.
- **Kill switch (browser):** when armed and the tunnel drops (core death,
  VPN revoke, notification Stop) or the user disconnects, Dart re-points
  the shield proxy at the dead loopback port **127.0.0.1:10809**
  (`kKillSwitchPort`, nothing listens there) so Gecko fails closed
  instead of leaking direct. Turning the switch off restores direct
  browsing. It shares the shield dependency above. For other apps in
  device mode, Android's own always-on VPN lockdown (system Settings) is
  the equivalent; we cannot set it programmatically.
- **DNS:** user picks Cloudflare/Google/Quad9/DoH/custom; the choice goes
  into Xray's `dns.servers`, and a routing rule sends all port-53 traffic
  from the SOCKS/TUN inbounds to the `dns` outbound, so resolution happens
  inside the tunnel with the chosen resolver. In device mode the
  VpnService builder DNS is the chosen plain IPs (1.1.1.1 destination
  fallback when a DoH resolver is chosen — resolution still happens in
  Xray's DNS module).
- Caveats the coordinator should know: (1) WebRTC UDP is not carried by
  an HTTP/SOCKS proxy route — the existing privacy pref (WebRTC off)
  covers the leak; (2) the engine's download fallback
  (`Downloads.kt` plain `HttpURLConnection`) bypasses both SOCKS and, for
  Netline itself, the TUN — downloads started that way go direct;
  routing them through `Proxy(Proxy.Type.SOCKS, 127.0.0.1:10808)` while
  the core runs is an engine-side follow-up; (3) Shadowsocks SIP002
  plugins (obfs/v2ray-plugin) are preserved on the model and warned about
  in the UI, but Xray does not execute ss plugins.

## Coordinator integration (exact)

1. **Gradle** (`android/app/build.gradle.kts`, dependencies block):
   ```kotlin
   implementation(files("libs/libv2ray.aar"))
   ```
   Optional size saver — our configs reference no geoip/geosite rules, so
   the 28 MB of geo assets can be dropped from the APK:
   ```kotlin
   android {
       androidResources {
           ignoreAssetsPattern = "geoip.dat:geosite.dat:geoip-only-cn-private.dat"
       }
   }
   ```
   (Keep them if geo routing rules are ever added; then also copy them to
   `filesDir/xray` before `initCoreEnv` use.)
2. **MainActivity** next to the existing registrations:
   ```kotlin
   import com.ahmed.netline.vpn.VpnPlugin
   // in configureFlutterEngine:
   VpnPlugin.register(flutterEngine, this)
   ```
3. **AndroidManifest.xml** — permissions (INTERNET, ACCESS_NETWORK_STATE,
   POST_NOTIFICATIONS and FOREGROUND_SERVICE already exist):
   ```xml
   <uses-permission android:name="android.permission.FOREGROUND_SERVICE_SPECIAL_USE" />
   ```
   Service (inside `<application>`; class name is exact):
   ```xml
   <service
       android:name=".vpn.NetlineVpnService"
       android:exported="false"
       android:foregroundServiceType="specialUse"
       android:permission="android.permission.BIND_VPN_SERVICE"
       android:label="Netline VPN">
       <intent-filter>
           <action android:name="android.net.VpnService" />
       </intent-filter>
       <property
           android:name="android.app.PROPERTY_SPECIAL_USE_FGS_SUBTYPE"
           android:value="vpn" />
       <meta-data
           android:name="android.net.VpnService.SUPPORTS_ALWAYS_ON"
           android:value="true" />
   </service>
   ```
   (Shape mirrors v2rayNG's CoreVpnService declaration, read 2026-12-20.
   No `:daemon` process — the core must stay in the app process for the
   channel/singleton design.)
4. **Menu entry** («المزيد»): push `VpnScreen(state: state)` from
   `lib/features/vpn_screen.dart`.
5. **Shield** (`assets/shield/`, agent A): add `"proxy"` to manifest
   permissions and a `setProxy` command. Reference implementation:
   ```js
   // state: settings.proxy = {enabled:false, host:"127.0.0.1", port:10808}
   // persisted with the existing saveState()/loadState() storage.local.
   browser.proxy.onRequest.addListener(
     (details) => {
       const p = settings.proxy;
       if (!p || !p.enabled) return [{ type: "direct" }];
       // Loopback itself must never be proxied.
       try {
         const u = new URL(details.url);
         if (u.hostname === "127.0.0.1" || u.hostname === "localhost") {
           return [{ type: "direct" }];
         }
       } catch (e) { /* fall through to proxy */ }
       return [{
         type: "socks",           // SOCKS5 in Firefox ProxyInfo
         host: p.host,
         port: p.port,
         proxyDNS: true,          // DNS resolved by the SOCKS server
         failoverTimeout: 5,
       }];
     },
     { urls: ["<all_urls>"] }
   );

   // in handleCommand:
   case "setProxy": {
     settings.proxy = {
       enabled: !!args.enabled,
       host: args.host || "127.0.0.1",
       port: args.port || 10808,
     };
     saveState();
     return { ok: true, proxy: settings.proxy };
   }
   ```
   Notes: never return `direct` as a failover after the socks entry —
   that would silently leak when the core dies (the kill switch relies
   on fail-closed). `browser.proxy.settings` does not exist on
   GeckoView; do not check it. After this lands, the Dart partial banner
   disappears automatically (it is driven by the command succeeding).

## Partials / limits (honest list)

- Browser routing + kill switch: implemented in the shield
  (`browser.proxy.onRequest`, `proxy` permission, dead-port kill switch);
  the UI still labels it partial live if the shield rejects `setProxy`.
  Not yet run on a device.
- QR import: **not implemented** — no QR/barcode library is in pubspec
  and Android has no platform barcode API. The import sheet says so;
  paste and file import work. Adding `zxing` core (Apache-2.0) or ML Kit
  later is a coordinator decision (new dependency).
- Device VPN: implemented end-to-end in code (consent, TUN, fd into
  Xray, notification with Stop, revoke handling) and Kotlin compiles,
  but **not yet run on a device** — needs an on-device test after
  coordinator integration, like the rest of Netline.
- No live connection test was performed: that requires a real user
  server, and shipping/using a ready-made test config is forbidden.
  Config correctness is covered by unit tests against the documented
  Xray JSON schema; first real connect uses the user's own server.
- One server at a time (no chaining/balancing), no per-app split
  tunnelling UI, no traffic statistics screen (the core exposes
  `queryAllOutboundTrafficStats` if wanted later; our config does not
  enable `stats` yet).

## Verification performed

- `flutter test test/vpn_test.dart` — 16/16 passed (four protocols incl.
  SIP002 + legacy ss + IPv6, REALITY/gRPC, edit round-trips, config
  generation for both modes, log scrubbing; fake example.com values only).
- `dart analyze` on the three Dart files — no errors/warnings (only the
  same info-level lints the rest of the project already has).
- Kotlin compiled standalone with the project's Kotlin 2.4.20 compiler
  embeddable against android-36 `android.jar`, Flutter's `flutter.jar`
  and the AAR's `classes.jar` (`-jvm-target 17`): clean, all classes
  produced. A full `./gradlew :app:compileDebugKotlin` was **not** run
  because the Gradle dependency line above is the coordinator's to add;
  run it right after integration.
