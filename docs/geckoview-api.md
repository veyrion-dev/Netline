# GeckoView API — verified against the real artifact

Verified 2026-12-20 by downloading the AAR and inspecting `classes.jar`
with `javap` (JDK 21), plus `assets/omni.ja` for extension-API schemas.
Nothing in the engine layer calls an API that is not listed here.

## Artifact

- Coordinates: `org.mozilla.geckoview:geckoview:162.0.20261214154921`
- Source: https://maven.mozilla.org/maven2/org/mozilla/geckoview/geckoview/162.0.20261214154921/
- AAR size: 240 MB, SHA-256 `e44d0062d8b3e36effc1d1a1e7069ec7eeed390861973211edbc3dd871dbf7dc`
- `BuildConfig.MOZ_APP_VERSION = "162.0.1"`, `MOZ_APP_BUILDID = "20261214154921"`,
  `GRE_MILESTONE = "162.0.1"` (constants read with `javap -constants`).
- `init()` returns `{geckoviewVersion: "162.0.1 (20261214154921)"}`.

## Classes / methods used (real signatures)

### Runtime
- `GeckoRuntime.create(Context, GeckoRuntimeSettings): GeckoRuntime`
- `runtime.getSettings(): GeckoRuntimeSettings`
- `runtime.getWebExtensionController(): WebExtensionController`
- `runtime.getStorageController(): StorageController`
- `runtime.setDelegate(GeckoRuntime.Delegate)` — `Delegate.onShutdown()`
- `runtime.setActivityDelegate(GeckoRuntime.ActivityDelegate)` —
  `GeckoResult<Intent> onStartActivityForResult(PendingIntent)`
- `GeckoRuntimeSettings.Builder`: `contentBlocking(ContentBlocking.Settings)`,
  `globalPrivacyControlEnabled(boolean)`, `extensionsWebAPIEnabled(boolean)`,
  `preferredColorScheme(int)` (`COLOR_SCHEME_SYSTEM=-1/LIGHT=0/DARK=1`),
  `trustedRecursiveResolverMode(int)` (`TRR_MODE_OFF=0/FIRST=2/ONLY=3/DISABLED=5`),
  `trustedRecursiveResolverUri(String)`, `allowInsecureConnections(int)`
  (`ALLOW_ALL=0/HTTPS_ONLY_PRIVATE=1/HTTPS_ONLY=2`), `build()`
- Live settings setters on `GeckoRuntimeSettings`:
  `setFingerprintingProtection(boolean)`,
  `setFingerprintingProtectionPrivateBrowsing(boolean)`,
  `setGlobalPrivacyControl(boolean)`,
  `setTrustedRecursiveResolverMode(int)`, `setTrustedRecursiveResolverUri(String)`,
  `setAllowInsecureConnections(int)`, `setPreferredColorScheme(int)`,
  `getContentBlocking(): ContentBlocking.Settings`

### ContentBlocking (ETP strict by default)
- `ContentBlocking.Settings.Builder`: `enhancedTrackingProtectionLevel(int)`
  (`EtpLevel.NONE=0/DEFAULT=1/STRICT=2`),
  `enhancedTrackingProtectionCategory(int)` (`EtpCategory.STANDARD=0/STRICT=1/CUSTOM=2`),
  `antiTracking(int)` (`AntiTracking.DEFAULT=46/STRICT=766`),
  `strictSocialTrackingProtection(boolean)`, `cookieBehavior(int)` /
  `cookieBehaviorPrivateMode(int)`
  (`CookieBehavior.ACCEPT_FIRST_PARTY_AND_ISOLATE_OTHERS=5` = total cookie protection),
  `cookiePurging(boolean)`, `safeBrowsing(int)` (`SafeBrowsing.DEFAULT=31744`),
  `queryParameterStrippingEnabled(boolean)`,
  `queryParameterStrippingPrivateBrowsingEnabled(boolean)`,
  `emailTrackerBlockingPrivateMode(boolean)`, `contentBlockingDatabase(boolean)`
- Live: `Settings.setQueryParameterStrippingEnabled(boolean)`,
  `setQueryParameterStrippingPrivateBrowsingEnabled(boolean)`
- `ContentBlocking.Delegate`: `onContentBlocked(GeckoSession, BlockEvent)`,
  `onContentLoaded(...)`; `BlockEvent.uri`, `isBlocking()`,
  `getAntiTrackingCategory()`, `getSafeBrowsingCategory()`,
  `getCookieBehaviorCategory()`

### Session / view
- `GeckoSession(GeckoSessionSettings)`, `open(GeckoRuntime)`, `close()`,
  `isOpen()`, `loadUri(String)`, `reload()`, `stop()`, `goBack()`,
  `goForward()`, `setActive(boolean)`, `getSettings()`
- `GeckoSessionSettings.Builder`: `usePrivateMode(boolean)`,
  `contextId(String)` (containers), `useTrackingProtection(boolean)`,
  `suspendMediaWhenInactive(boolean)`, `build()`
- Delegate setters: `setNavigationDelegate`, `setProgressDelegate`,
  `setContentDelegate`, `setHistoryDelegate`, `setPermissionDelegate`,
  `setPromptDelegate`, `setMediaDelegate`, `setMediaSessionDelegate`,
  `setContentBlockingDelegate`
- `GeckoView(Context)`, `setSession(GeckoSession)`, `releaseSession(): GeckoSession`

### Delegates (all default methods; we override)
- `NavigationDelegate`: `onLocationChange(session, String, List<ContentPermission>, Boolean)`,
  `onCanGoBack/Forward(session, boolean)`,
  `onLoadRequest(session, LoadRequest): GeckoResult<AllowOrDeny>`
  (`LoadRequest.uri/triggerUri/target/isRedirect/hasUserGesture/isDirectNavigation`,
  `TARGET_WINDOW_NEW`), `onNewSession(session, String): GeckoResult<GeckoSession>`,
  `onLoadError(session, String, WebRequestError): GeckoResult<String>`
  (returning null = built-in error page; `WebRequestError.code/category`)
- `ProgressDelegate`: `onPageStart(session, String)`, `onPageStop(session, boolean)`,
  `onProgressChange(session, int)`, `onSecurityChange(session, SecurityInformation)`
  (`isSecure/origin/host`)
- `ContentDelegate`: `onTitleChange(session, String)`, `onFullScreen(session, boolean)`,
  `onCloseRequest`, `onCrash`, `onKill`,
  `onContextMenu(session, int, int, ContextElement)`
  (`baseUri/linkUri/title/altText/type/srcUri/linkText`),
  `onExternalResponse(session, WebResponse)` — **the download path**;
  `WebResponse extends WebMessage` with `uri`, `headers: Map<String,String>`,
  `statusCode`, `body: InputStream`. We stream `body` to disk when present
  (authenticated by the session), else fall back to HttpURLConnection.
  `onSlowScript(session, String): GeckoResult<SlowScriptResponse>` (null = continue)
- `HistoryDelegate`: `onVisited(session, String, String, int): GeckoResult<Boolean>`,
  `getVisited(session, String[]): GeckoResult<boolean[]>`,
  `hasVisitedHostSince(session, String, long, long): GeckoResult<Boolean>`
- `PermissionDelegate`: `onAndroidPermissionsRequest(session, String[], Callback)`
  (`grant()/reject()`), `onContentPermissionRequest(session, ContentPermission):
  GeckoResult<Integer>` (`ContentPermission.uri/permission/value`,
  `VALUE_ALLOW=1/VALUE_DENY=2`, `PERMISSION_GEOLOCATION` etc.),
  `onMediaPermissionRequest(session, String, MediaSource[], MediaSource[], MediaCallback)`
  (`MediaCallback.grant(MediaSource, MediaSource)/reject()`)
- `PromptDelegate`: alert/button (`ButtonPrompt.confirm(int)`,
  `Type.POSITIVE=0/NEGATIVE=2`), text (`confirm(String)`), auth
  (`AuthPrompt.authOptions.username`, `confirm(String,String)`), choice
  (`ChoicePrompt.type` `Type.MENU=1/SINGLE=2/MULTIPLE=3`, `choices[].label/selected`,
  `confirm(Choice)/confirm(Choice[])`), color/date-time (`confirm(String)`),
  file (`FilePrompt.type` `Type.SINGLE=1/MULTIPLE=2`, `mimeTypes[]`,
  `confirm(Context, Uri)/confirm(Context, Uri[])`), popup/redirect/before-unload/
  repost/folder-upload (`confirm(AllowOrDeny)`), share (`text/uri`, `dismiss()`),
  `onLoginSave(session, AutocompleteRequest<LoginSaveOption>)`
  (`options[0].value` = `Autocomplete.LoginEntry{origin,username,password}`),
  address/credit-card/login-select/certificate prompts (dismissed explicitly —
  Netline does not use Gecko autofill storage). All prompts return
  `GeckoResult<PromptResponse>`; `BasePrompt.dismiss()`.
- `MediaDelegate.onRecordingStatusChanged(session, RecordingDevice[])`
  (`RecordingDevice.status: long`, `Status.RECORDING=0/INACTIVE=1`)
- `MediaSession.Delegate`: `onMetadata(session, MediaSession, Metadata{title,artist,album})`,
  `onPlay/onPause/onDeactivated`, `onFullscreen(session, MediaSession, boolean, ElementMetadata)`

### WebExtensions
- `WebExtensionController.ensureBuiltIn(String uri, String id): GeckoResult<WebExtension>`
  — shield installed from `resource://android/assets/shield/`,
  id `netline-shield@ahmed.netline` (must match manifest gecko id).
- `install(String uri)`, `install(String uri, String installationMethod)`
  (`INSTALLATION_METHOD_FROM_FILE="install-from-file"`, `..._MANAGER="manager"`),
  `list(): GeckoResult<List<WebExtension>>`, `uninstall(WebExtension)`,
  `enable(WebExtension, int)` / `disable(WebExtension, int)`
  (`EnableSource.USER=1/APP=2`), `setTabActive(GeckoSession, boolean)`,
  `setPromptDelegate(PromptDelegate)`
- `WebExtensionController.PromptDelegate`:
  `onInstallPromptRequest(ext, String[], String[], String[]):
  GeckoResult<PermissionPromptResponse>` (`PermissionPromptResponse(Boolean,Boolean,Boolean)`),
  `onUpdatePrompt/onOptionalPrompt(...): GeckoResult<AllowOrDeny>`
- `WebExtension`: `id`, `location`, `isBuiltIn`, `metaData`
  (`MetaData.name/description/version/enabled/homepageUrl/optionsPageUrl/...`),
  `setMessageDelegate(MessageDelegate, String nativeApp)`,
  `setTabDelegate(TabDelegate)`
- `WebExtension.MessageDelegate`: `onMessage(String, Object, MessageSender):
  GeckoResult<Object>`, `onConnect(Port)`; `MessageSender.session/url/environmentType`
- `WebExtension.Port`: `postMessage(JSONObject)`, `setDelegate(PortDelegate)`,
  `sender`, `name`; `PortDelegate.onPortMessage(Object, Port)`, `onDisconnect(Port)`
- `WebExtension.TabDelegate.onNewTab(ext, CreateTabDetails{url,cookieStoreId,active,...}):
  GeckoResult<GeckoSession>`
- Native messaging: verified in `omni.ja` —
  `ExtensionParent.openNative` requires the privileged **`geckoViewAddons`**
  permission (also `nativeMessaging` is Android-privileged). The app name is
  chosen by us: extension uses `connectNative("netline")` /
  `sendNativeMessage("netline", ...)` and Kotlin registers the message
  delegate under `"netline"` (plus `"browser"` fallback registration).

### Storage
- `runtime.getStorageController(): StorageController`
- `clearData(long flags)`, `clearDataFromHost(String, long)`,
  `clearDataFromBaseDomain(String, long)`, `clearDataForSessionContext(String)`
  — all `GeckoResult<Void>` except the last; `ClearFlags.ALL/COOKIES/
  NETWORK_CACHE/IMAGE_CACHE/DOM_STORAGES/AUTH_SESSIONS/PERMISSIONS/
  ALL_CACHES/SITE_SETTINGS/SITE_DATA`

### GeckoResult
- `GeckoResult.fromValue(T)`, `fromException(Throwable)`, `allow()`, `deny()`,
  `accept(Consumer<T>, Consumer<Throwable>)`, `complete(T)`,
  `completeExceptionally(Throwable)`

## Extension APIs used by the shield (verified in omni.ja schemas)

- `webRequest.onBeforeRequest/onBeforeSendHeaders/onHeadersReceived` with
  `blocking` (MV2 manifest) — network blocking, HTTPS upgrade, query
  stripping, Sec-GPC header, cookie-header control.
- `browser.privacy` (schema `privacy.json` in omni.ja):
  `privacy.network.peerConnectionEnabled`, `webRTCIPHandlingPolicy`,
  `httpsOnlyMode`, `globalPrivacyControl`;
  `privacy.websites.resistFingerprinting`. Permission: `"privacy"`.
  **DoH has no extension API** — applied natively via TRR runtime settings.
- `browser.proxy.onRequest` (schema `proxy.json` in omni.ja; permission
  `"proxy"`): shield command `setProxy {enabled,host,port}` routes all
  URLs through `[{type:"socks",host,port,proxyDNS:true,failoverTimeout:5}]`
  except loopback (direct); disabled = direct. No direct failover after
  the socks entry (VPN kill switch is fail-closed on dead port 10809).
  `browser.proxy.settings` does not exist on GeckoView and is not used.
  Kotlin mirrors setProxy into `DownloadManager.socksProxy` so
  HttpURLConnection downloads use `Proxy(Proxy.Type.SOCKS, …)` too.
- `tabs.query({active:true})`, `tabs.executeScript(tabId,{code})` (eval),
  `tabs.sendMessage`, `storage.local`, `alarms`, content scripts,
  `runtime.connectNative/sendNativeMessage`, `runtime.getURL`, IndexedDB
  (list texts; storage.local quota too small), `DecompressionStream("gzip")`
  for the bundled lists.

## Filter lists: provenance and licence

- Bundled 2026-12-20: EasyList + EasyPrivacy, version `202612201532`
  (Last modified 20 Dec 2026 15:32 UTC), gzipped in
  `assets/shield/lists/` (753 KB + 420 KB; 83,693 + 54,770 lines).
  Downloaded from the official mirror
  https://easylist-downloads.adblockplus.org/easylist.txt and
  https://easylist-downloads.adblockplus.org/easyprivacy.txt
  (easylist.to truncated transfers through this VM's proxy; same version
  stamp). Runtime auto-update fetches https://easylist.to/easylist/easylist.txt
  and https://easylist.to/easylist/easyprivacy.txt every 4 days (the lists'
  stated expiry) into IndexedDB, falling back to the bundled copy offline.
- Licence (https://easylist.to/pages/licence.html, fetched 2026-12-20):
  dual-licensed **GPLv3 (or later)** and **CC BY-SA 3.0 Unported (or later)**;
  attribution: "The EasyList authors (https://easylist.to/)". Netline is a
  personal-use app; if it is ever distributed, keep this attribution and the
  list headers (they are preserved inside the bundled files).

## Honest partials / limits

- **Not yet run on a device.** Kotlin compiles (see build report) and the
  filter engine was exercised in Node against the real lists
  (137,246 rules parsed, 294 unsupported, ~1.9 s parse on this VM; known
  trackers blocked, first-party assets untouched), but GeckoView runtime
  behaviour (shield connect, PlatformView rendering, prompts) needs an on-device test.
- Filter engine is an ABP subset: no procedural cosmetic (`:has-text`,
  `:xpath`, `:matches-css`), no `redirect`/`csp`/`removeparam` semantics
  (treated as plain block), no `$denyallow`; unknown options skip the rule.
  294 of ~138k rules unsupported. Generic cosmetic selectors (13,633) are
  injected as chunked CSS — heavy pages may feel it; `generichide` sites
  (e.g. YouTube) skip them as the lists intend.
- HTTPS upgrade has no automatic fallback if a site has no HTTPS (the
  shield redirects; Gecko shows its error page). Per-site `shieldOff`
  disables it. Runtime `HTTPS_ONLY_PRIVATE` is also set when the
  httpsUpgrade privacy pref is on.
- `loginForm` events include `password` in addition to SPEC's
  `{host, username}` — without it Dart's password manager cannot save the
  login. The event never leaves the device.
- Extra events beyond SPEC (Dart may ignore): `canGoBack`, `canGoForward`,
  `securityChange`, `contextMenu`, `tabCloseRequest`, `recordingStatus`,
  `mediaSession`, `mediaState`, `shieldReady`. `newTabRequest` may carry
  `tabId` of a session already created by GeckoView — Dart adopting that id
  in `createTab` reuses the session instead of creating a second one.
- Downloads from `onExternalResponse` stream from the session body:
  pause suspends reading (long pauses may kill the stream → `downloadError`,
  restart from URL). `startDownload` downloads support true Range resume.
  Finished files land in the app-specific external Downloads dir;
  `saveToDownloads` copies to public Downloads via MediaStore (API 29+).
- Video playback (`playMedia isVideo`) uses a full-screen SurfaceView
  overlay on the Activity decor view (no extra Activity is declared in the
  manifest, which the coordinator owns). Background = audio only.
  Notification has play/pause + stop.
- Date/time and color prompts use text fields pre-filled with the current
  value (exact HTML format round-trips) instead of native pickers.
- Folder upload prompt is denied explicitly. Gecko autofill
  (address/card/login-select) is dismissed — Netline's own managers in Dart
  own that data.
- Add-on install prompt is auto-granted because installs are user-initiated
  from Dart UI; there is no per-permission consent dialog yet.
- PlatformView: Dart should use hybrid composition (PlatformViewLink /
  AndroidView with hybrid) — GeckoView's SurfaceView does not composite
  reliably in virtual-display mode.
- `evalActive` runs via `tabs.executeScript` in the active tab; results are
  JSON strings per SPEC. Pages where content scripts cannot run
  (about:, moz-extension:) will error explicitly.
