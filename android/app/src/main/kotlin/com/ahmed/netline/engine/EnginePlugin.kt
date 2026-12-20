package com.ahmed.netline.engine

import android.app.Activity
import android.app.role.RoleManager
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import android.view.View
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import org.json.JSONObject
import org.mozilla.geckoview.AllowOrDeny
import org.mozilla.geckoview.BuildConfig
import org.mozilla.geckoview.ContentBlocking
import org.mozilla.geckoview.GeckoResult
import org.mozilla.geckoview.GeckoRuntime
import org.mozilla.geckoview.GeckoRuntimeSettings
import org.mozilla.geckoview.GeckoSession
import org.mozilla.geckoview.GeckoSessionSettings
import org.mozilla.geckoview.GeckoView
import org.mozilla.geckoview.StorageController
import org.mozilla.geckoview.WebExtension
import org.mozilla.geckoview.WebExtensionController
import java.io.File
import java.lang.ref.WeakReference
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger

/** One browser tab: a GeckoSession plus the state Dart cares about. */
internal class TabState(
    val id: String,
    val session: GeckoSession,
    val private: Boolean,
    val container: String?
) {
    @Volatile var url: String = ""
    @Volatile var title: String = ""
    @Volatile var loading: Boolean = false
    @Volatile var canGoBack: Boolean = false
    @Volatile var canGoForward: Boolean = false
    @Volatile var blockedCount: Int = 0
    @Volatile var lastBlockedEmitMs: Long = 0
}

/**
 * Netline engine layer: GeckoView runtime, tabs, the built-in shield
 * WebExtension, Firefox add-ons, downloads, media and device helpers.
 *
 * Implements the SPEC channel contract literally:
 *  - MethodChannel `netline/engine`
 *  - EventChannel  `netline/events`  (maps with `type` and `tabId`)
 *  - PlatformView  `netline/gecko`   (creation param {tabId})
 *
 * MainActivity (coordinator-owned) calls [register] and [handleIntent].
 */
object EnginePlugin {

    const val SHIELD_ID = "netline-shield@ahmed.netline"
    private const val SHIELD_LOCATION = "resource://android/assets/shield/"
    private const val NATIVE_APP = "netline"

    private var flutterEngineRef: WeakReference<FlutterEngine>? = null
    private var activityRef: WeakReference<Activity>? = null
    private var appContext: Context? = null

    @Volatile private var runtime: GeckoRuntime? = null
    @Volatile private var shieldExtension: WebExtension? = null
    @Volatile private var shieldPort: WebExtension.Port? = null
    @Volatile private var shieldReady = false

    private val tabs = ConcurrentHashMap<String, TabState>()
    @Volatile private var activeTabId: String = ""

    private var eventSink: EventChannel.EventSink? = null
    private val pendingEvents = ArrayDeque<Map<String, Any?>>()
    private var pendingExternalUrl: String? = null

    private val requestCodeCounter = AtomicInteger(0x4E00)
    private val activityResultCallbacks =
        ConcurrentHashMap<Int, (Int, Intent?) -> Unit>()
    private val permissionCallbacks =
        ConcurrentHashMap<Int, (Boolean) -> Unit>()

    private val shieldPending =
        ConcurrentHashMap<String, (result: Any?, error: String?) -> Unit>()
    private val shieldQueue = ArrayDeque<() -> Unit>()

    // ------------------------------------------------------------------
    // Registration / intents
    // ------------------------------------------------------------------

    @JvmStatic
    fun register(flutterEngine: FlutterEngine, activity: Activity) {
        flutterEngineRef = WeakReference(flutterEngine)
        activityRef = WeakReference(activity)
        appContext = activity.applicationContext
        DownloadManager.init(activity)

        // A real FlutterPlugin so we receive activity-result and permission
        // callbacks without touching MainActivity.
        flutterEngine.plugins.add(EngineFlutterPlugin())

        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MethodChannel(messenger, "netline/engine").setMethodCallHandler { call, result ->
            handleMethod(call, result)
        }
        EventChannel(messenger, "netline/events").setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, sink: EventChannel.EventSink?) {
                    eventSink = sink
                    val queued = synchronized(pendingEvents) {
                        val copy = pendingEvents.toList()
                        pendingEvents.clear()
                        copy
                    }
                    queued.forEach { sink?.success(it) }
                    pendingExternalUrl?.let { url ->
                        pendingExternalUrl = null
                        sink?.success(
                            mapOf("type" to "externalUrl", "tabId" to "", "url" to url)
                        )
                    }
                }

                override fun onCancel(arguments: Any?) {
                    eventSink = null
                }
            }
        )
        flutterEngine.platformViewsController.registry.registerViewFactory(
            "netline/gecko", GeckoViewFactory()
        )
    }

    @JvmStatic
    fun handleIntent(intent: Intent?) {
        if (intent == null) return
        val url: String? = when (intent.action) {
            Intent.ACTION_VIEW -> intent.dataString
            Intent.ACTION_SEND -> intent.getStringExtra(Intent.EXTRA_TEXT)
            Intent.ACTION_WEB_SEARCH -> intent.getStringExtra("query")
            Intent.ACTION_SEARCH -> intent.getStringExtra("query")
            else -> null
        }
        if (url.isNullOrBlank()) return
        if (eventSink == null) {
            pendingExternalUrl = url
        } else {
            emit(mapOf("type" to "externalUrl", "tabId" to "", "url" to url))
        }
    }

    internal fun currentActivity(): Activity? = activityRef?.get()

    internal fun emit(event: Map<String, Any?>) {
        onMain {
            val sink = eventSink
            if (sink == null) {
                synchronized(pendingEvents) {
                    if (pendingEvents.size < 200) pendingEvents.addLast(event)
                }
            } else {
                sink.success(event)
            }
        }
    }

    /** Blocked-counter event, throttled per tab to avoid flooding Dart. */
    internal fun emitBlocked(tab: TabState, host: String, category: String) {
        val now = System.currentTimeMillis()
        if (now - tab.lastBlockedEmitMs < 400) return
        tab.lastBlockedEmitMs = now
        emit(
            mapOf(
                "type" to "blocked", "tabId" to tab.id,
                "count" to tab.blockedCount, "host" to host, "category" to category
            )
        )
    }

    // ------------------------------------------------------------------
    // Runtime
    // ------------------------------------------------------------------

    @Synchronized
    internal fun ensureRuntime(): GeckoRuntime {
        runtime?.let { return it }
        val context = appContext
            ?: currentActivity()?.applicationContext
            ?: throw IllegalStateException("EnginePlugin.register was not called")

        val contentBlocking = ContentBlocking.Settings.Builder()
            // Enhanced Tracking Protection: strict by default.
            .enhancedTrackingProtectionLevel(ContentBlocking.EtpLevel.STRICT)
            .enhancedTrackingProtectionCategory(ContentBlocking.EtpCategory.STRICT)
            .antiTracking(ContentBlocking.AntiTracking.STRICT)
            .strictSocialTrackingProtection(true)
            .cookieBehavior(ContentBlocking.CookieBehavior.ACCEPT_FIRST_PARTY_AND_ISOLATE_OTHERS)
            .cookieBehaviorPrivateMode(ContentBlocking.CookieBehavior.ACCEPT_FIRST_PARTY_AND_ISOLATE_OTHERS)
            .cookiePurging(true)
            .safeBrowsing(ContentBlocking.SafeBrowsing.DEFAULT)
            .queryParameterStrippingEnabled(true)
            .queryParameterStrippingPrivateBrowsingEnabled(true)
            .emailTrackerBlockingPrivateMode(true)
            .contentBlockingDatabase(true)
            .build()

        val settings = GeckoRuntimeSettings.Builder()
            .contentBlocking(contentBlocking)
            .globalPrivacyControlEnabled(true)
            .extensionsWebAPIEnabled(true)
            .preferredColorScheme(GeckoRuntimeSettings.COLOR_SCHEME_SYSTEM)
            // DNS-over-HTTPS on by default (TRR-first, Cloudflare resolver);
            // shieldCommand setPrivacyPrefs can change/disable it at runtime.
            .trustedRecursiveResolverMode(GeckoRuntimeSettings.TRR_MODE_FIRST)
            .trustedRecursiveResolverUri("https://cloudflare-dns.com/dns-query")
            .allowInsecureConnections(GeckoRuntimeSettings.ALLOW_ALL)
            .build()

        val created = GeckoRuntime.create(context, settings)
        created.settings.setFingerprintingProtection(true)
        created.settings.setFingerprintingProtectionPrivateBrowsing(true)
        created.setDelegate(object : GeckoRuntime.Delegate {
            override fun onShutdown() {
                runtime = null
                shieldReady = false
                shieldPort = null
            }
        })
        created.setActivityDelegate(object : GeckoRuntime.ActivityDelegate {
            override fun onStartActivityForResult(
                pendingIntent: android.app.PendingIntent
            ): GeckoResult<Intent> {
                val result = GeckoResult<Intent>()
                val activity = currentActivity()
                if (activity == null) {
                    result.completeExceptionally(IllegalStateException("no activity"))
                    return result
                }
                val code = requestCodeCounter.incrementAndGet()
                activityResultCallbacks[code] = { _, data ->
                    if (data != null) result.complete(data)
                    else result.completeExceptionally(IllegalStateException("cancelled"))
                }
                onMain {
                    try {
                        activity.startIntentSenderForResult(
                            pendingIntent.intentSender, code, null, 0, 0, 0
                        )
                    } catch (e: Exception) {
                        activityResultCallbacks.remove(code)
                        result.completeExceptionally(e)
                    }
                }
                return result
            }
        })
        created.webExtensionController.setPromptDelegate(AddonPromptDelegate)
        runtime = created
        installShield(created)
        return created
    }

    // ------------------------------------------------------------------
    // Shield WebExtension bridge
    // ------------------------------------------------------------------

    private fun installShield(rt: GeckoRuntime) {
        rt.webExtensionController.ensureBuiltIn(SHIELD_LOCATION, SHIELD_ID)
            .accept({ extension ->
                if (extension != null) {
                    shieldExtension = extension
                    extension.setMessageDelegate(ShieldMessageDelegate, NATIVE_APP)
                    // Fallback name used by some GeckoView samples; harmless
                    // if never used.
                    extension.setMessageDelegate(ShieldMessageDelegate, "browser")
                    extension.setTabDelegate(ShieldTabDelegate)
                }
            }, { error ->
                emit(
                    mapOf(
                        "type" to "loadError", "tabId" to "", "url" to "",
                        "message" to "shield install failed: ${error?.message}"
                    )
                )
            })
    }

    private object ShieldTabDelegate : WebExtension.TabDelegate {
        override fun onNewTab(
            extension: WebExtension,
            details: WebExtension.CreateTabDetails
        ): GeckoResult<GeckoSession> {
            val tab = createTabInternal(
                id = "tab-" + UUID.randomUUID().toString(),
                private = false,
                container = details.cookieStoreId
            )
            emit(
                mapOf(
                    "type" to "newTabRequest", "tabId" to tab.id,
                    "url" to (details.url ?: "")
                )
            )
            return GeckoResult.fromValue(tab.session)
        }
    }

    private object ShieldMessageDelegate : WebExtension.MessageDelegate {
        override fun onMessage(
            nativeApp: String,
            message: Any,
            sender: WebExtension.MessageSender
        ): GeckoResult<Any>? {
            handleShieldMessage(message, sender.session)
            return GeckoResult.fromValue<Any>(JSONObject().put("ok", true))
        }

        override fun onConnect(port: WebExtension.Port) {
            shieldPort = port
            port.setDelegate(object : WebExtension.PortDelegate {
                override fun onPortMessage(message: Any, port: WebExtension.Port) {
                    handleShieldMessage(message, port.sender?.session)
                }

                override fun onDisconnect(port: WebExtension.Port) {
                    if (shieldPort === port) {
                        shieldPort = null
                        shieldReady = false
                    }
                }
            })
            shieldReady = true
            val queued = synchronized(shieldQueue) {
                val copy = shieldQueue.toList()
                shieldQueue.clear()
                copy
            }
            queued.forEach { it() }
        }
    }

    private fun handleShieldMessage(message: Any, senderSession: GeckoSession?) {
        val map = jsonToMap(message) as? Map<*, *> ?: return
        val type = map["type"]?.toString() ?: return
        if (type == "response") {
            val requestId = map["requestId"]?.toString() ?: return
            val callback = shieldPending.remove(requestId) ?: return
            val error = map["error"]?.toString()
            onMain { callback(map["result"], error) }
            return
        }
        val tabId = tabIdForSession(senderSession)
            ?: tabIdForUrl(map["url"]?.toString())
            ?: activeTabId
        val tab = tabs[tabId]
        when (type) {
            "blocked" -> {
                if (tab != null) {
                    tab.blockedCount++
                    emitBlocked(
                        tab,
                        map["host"]?.toString() ?: hostOf(tab.url),
                        map["category"]?.toString() ?: "shield"
                    )
                }
            }
            "mediaDetected" -> emit(
                mapOf(
                    "type" to "mediaDetected", "tabId" to tabId,
                    "items" to (map["items"] ?: emptyList<Any>()),
                    "url" to (map["url"]?.toString() ?: "")
                )
            )
            "loginForm" -> emit(
                mapOf(
                    "type" to "loginForm", "tabId" to tabId,
                    "host" to (map["host"]?.toString() ?: ""),
                    "username" to (map["username"]?.toString() ?: ""),
                    // Included so Dart's password manager can save it; the
                    // event never leaves the device. See docs/geckoview-api.md.
                    "password" to (map["password"]?.toString() ?: "")
                )
            )
            "ready" -> {
                shieldReady = true
                emit(
                    mapOf(
                        "type" to "shieldReady", "tabId" to "",
                        "version" to (map["version"]?.toString() ?: "")
                    )
                )
            }
            else -> {
                // Forward anything else verbatim with type/tabId attached.
                val event = HashMap<String, Any?>()
                for ((k, v) in map) event[k.toString()] = v
                event["tabId"] = tabId
                emit(event)
            }
        }
    }

    private fun tabIdForSession(session: GeckoSession?): String? {
        if (session == null) return null
        return tabs.values.firstOrNull { it.session === session }?.id
    }

    private fun tabIdForUrl(url: String?): String? {
        if (url.isNullOrBlank()) return null
        return tabs.values.firstOrNull { it.url == url }?.id
            ?: tabs.values.firstOrNull { hostOf(it.url) == hostOf(url) && hostOf(url).isNotEmpty() }?.id
    }

    /**
     * Send a command to the shield extension and await its response.
     * Commands issued before the shield connects are queued (max ~15 s).
     */
    internal fun shieldCommand(
        command: String,
        args: Map<String, Any?>,
        callback: (result: Any?, error: String?) -> Unit
    ) {
        val requestId = UUID.randomUUID().toString()
        shieldPending[requestId] = callback
        val send = {
            val port = shieldPort
            if (port == null) {
                shieldPending.remove(requestId)
                callback(null, "shield extension is not connected yet")
            } else {
                val payload = JSONObject()
                    .put("command", command)
                    .put("args", mapToJson(args))
                    .put("requestId", requestId)
                try {
                    port.postMessage(payload)
                } catch (e: Exception) {
                    shieldPending.remove(requestId)
                    callback(null, "shield postMessage failed: ${e.message}")
                }
            }
        }
        if (shieldPort != null) {
            send()
        } else {
            ensureRuntime()
            synchronized(shieldQueue) { shieldQueue.addLast(send) }
            mainHandler.postDelayed({
                val stillQueued = synchronized(shieldQueue) { shieldQueue.remove(send) }
                if (stillQueued) {
                    shieldPending.remove(requestId)
                    callback(null, "shield extension did not connect within 15 seconds")
                }
            }, 15_000)
        }
        // Response timeout so Dart futures never hang forever.
        mainHandler.postDelayed({
            val pending = shieldPending.remove(requestId)
            pending?.invoke(null, "shield command '$command' timed out")
        }, 20_000)
    }

    // ------------------------------------------------------------------
    // Tabs
    // ------------------------------------------------------------------

    internal fun createTabInternal(id: String, private: Boolean, container: String?): TabState {
        tabs[id]?.let { return it }
        val rt = ensureRuntime()
        val settings = GeckoSessionSettings.Builder()
            .usePrivateMode(private)
            .useTrackingProtection(true)
            .suspendMediaWhenInactive(false)
            .apply {
                if (!container.isNullOrBlank()) contextId(container)
            }
            .build()
        val session = GeckoSession(settings)
        val tab = TabState(id, session, private, container)
        TabDelegates(tab).attach(session)
        tabs[id] = tab
        if (!session.isOpen) session.open(rt)
        return tab
    }

    private fun tabOrThrow(id: String?): TabState {
        if (id.isNullOrBlank()) throw IllegalArgumentException("missing tab id")
        return tabs[id] ?: throw IllegalStateException("unknown tab: $id")
    }

    // ------------------------------------------------------------------
    // Activity-result / permission plumbing (used by Delegates too)
    // ------------------------------------------------------------------

    internal fun startActivityForResult(
        intent: Intent,
        callback: (resultCode: Int, data: Intent?) -> Unit
    ) {
        val activity = currentActivity()
        if (activity == null) {
            callback(Activity.RESULT_CANCELED, null)
            return
        }
        val code = requestCodeCounter.incrementAndGet()
        activityResultCallbacks[code] = callback
        onMain {
            try {
                activity.startActivityForResult(intent, code)
            } catch (e: Exception) {
                activityResultCallbacks.remove(code)
                callback(Activity.RESULT_CANCELED, null)
            }
        }
    }

    internal fun requestAndroidPermissions(
        permissions: Array<String>,
        callback: (Boolean) -> Unit
    ) {
        val activity = currentActivity()
        if (activity == null) {
            callback(false)
            return
        }
        val missing = permissions.filter {
            ContextCompat.checkSelfPermission(activity, it) != PackageManager.PERMISSION_GRANTED
        }
        if (missing.isEmpty()) {
            callback(true)
            return
        }
        val code = requestCodeCounter.incrementAndGet()
        permissionCallbacks[code] = callback
        onMain { activity.requestPermissions(missing.toTypedArray(), code) }
    }

    internal fun pickFiles(mime: String, multiple: Boolean, callback: (List<Uri>) -> Unit) {
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = mime.ifBlank { "*/*" }
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, multiple)
        }
        startActivityForResult(intent) { resultCode, data ->
            if (resultCode != Activity.RESULT_OK || data == null) {
                callback(emptyList())
                return@startActivityForResult
            }
            val uris = mutableListOf<Uri>()
            data.clipData?.let { clip ->
                for (i in 0 until clip.itemCount) clip.getItemAt(i).uri?.let { uris.add(it) }
            }
            if (uris.isEmpty()) data.data?.let { uris.add(it) }
            callback(uris)
        }
    }

    internal fun shareText(text: String) {
        val activity = currentActivity() ?: return
        val intent = Intent(Intent.ACTION_SEND).apply {
            type = "text/plain"
            putExtra(Intent.EXTRA_TEXT, text)
        }
        onMain {
            try {
                activity.startActivity(Intent.createChooser(intent, null))
            } catch (e: Exception) { /* no handler */ }
        }
    }

    internal fun openExternal(url: String) {
        val activity = currentActivity() ?: return
        onMain {
            try {
                activity.startActivity(
                    Intent(Intent.ACTION_VIEW, Uri.parse(url))
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                )
            } catch (e: Exception) { /* no handler for scheme */ }
        }
    }

    // ------------------------------------------------------------------
    // Add-ons
    // ------------------------------------------------------------------

    private object AddonPromptDelegate : WebExtensionController.PromptDelegate {
        // Installs are initiated by the user from Dart UI, so grant.
        override fun onInstallPromptRequest(
            extension: WebExtension,
            permissions: Array<String>,
            origins: Array<String>,
            dataCollectionPermissions: Array<String>
        ): GeckoResult<WebExtension.PermissionPromptResponse> =
            GeckoResult.fromValue(
                WebExtension.PermissionPromptResponse(true, true, false)
            )

        override fun onUpdatePrompt(
            extension: WebExtension,
            permissions: Array<String>,
            origins: Array<String>,
            dataCollectionPermissions: Array<String>
        ): GeckoResult<AllowOrDeny> = GeckoResult.allow()

        override fun onOptionalPrompt(
            extension: WebExtension,
            permissions: Array<String>,
            origins: Array<String>,
            dataCollectionPermissions: Array<String>
        ): GeckoResult<AllowOrDeny> = GeckoResult.allow()
    }

    private fun addonMap(extension: WebExtension): Map<String, Any?> = mapOf(
        "id" to extension.id,
        "name" to (extension.metaData.name ?: extension.id),
        "version" to (extension.metaData.version ?: ""),
        "enabled" to extension.metaData.enabled,
        "description" to (extension.metaData.description ?: ""),
        "isBuiltIn" to extension.isBuiltIn,
        "homepageUrl" to (extension.metaData.homepageUrl ?: ""),
        "optionsPageUrl" to (extension.metaData.optionsPageUrl ?: "")
    )

    private fun withAddon(
        id: String,
        result: MethodChannel.Result,
        action: (WebExtension) -> Unit
    ) {
        if (id == SHIELD_ID) {
            result.error("shield", "the built-in shield cannot be modified", null)
            return
        }
        ensureRuntime().webExtensionController.list().accept({ list ->
            val extension = list?.firstOrNull { it.id == id }
            if (extension == null) {
                onMain { result.error("not_found", "add-on not found: $id", null) }
            } else {
                action(extension)
            }
        }, { error ->
            onMain { result.error("addons", error?.message ?: "list failed", null) }
        })
    }

    // ------------------------------------------------------------------
    // Method channel dispatch
    // ------------------------------------------------------------------

    private fun handleMethod(call: MethodCall, result: MethodChannel.Result) {
        try {
            dispatch(call, result)
        } catch (e: Exception) {
            result.error("engine", e.message ?: e.toString(), null)
        }
    }

    @Suppress("UNCHECKED_CAST")
    private fun dispatch(call: MethodCall, result: MethodChannel.Result) {
        fun argString(key: String): String? = call.argument<Any>(key)?.toString()
        fun argBool(key: String, default: Boolean = false): Boolean =
            (call.argument<Any>(key) as? Boolean) ?: default

        when (call.method) {
            "init" -> {
                ensureRuntime()
                result.success(
                    mapOf(
                        "geckoviewVersion" to
                            "${BuildConfig.MOZ_APP_VERSION} (${BuildConfig.MOZ_APP_BUILDID})"
                    )
                )
            }

            "createTab" -> {
                val id = argString("id") ?: throw IllegalArgumentException("missing id")
                createTabInternal(id, argBool("private"), argString("container"))
                result.success(null)
            }

            "closeTab" -> {
                val id = argString("id") ?: throw IllegalArgumentException("missing id")
                val tab = tabs.remove(id)
                if (tab != null) {
                    try { tab.session.close() } catch (e: Exception) { /* ignore */ }
                    if (activeTabId == id) activeTabId = ""
                }
                result.success(null)
            }

            "setActiveTab" -> {
                val id = argString("id") ?: throw IllegalArgumentException("missing id")
                val tab = tabOrThrow(id)
                tabs.values.forEach { it.session.setActive(it.id == id) }
                activeTabId = id
                // Lets the shield's tabs.query({active:true}) find this tab.
                try {
                    ensureRuntime().webExtensionController.setTabActive(tab.session, true)
                } catch (e: Exception) { /* non-fatal */ }
                result.success(null)
            }

            "loadUrl" -> {
                val tab = tabOrThrow(argString("id"))
                val url = argString("url") ?: throw IllegalArgumentException("missing url")
                tab.url = url
                tab.session.loadUri(url)
                result.success(null)
            }

            "goBack" -> {
                tabOrThrow(argString("id")).session.goBack()
                result.success(null)
            }

            "goForward" -> {
                tabOrThrow(argString("id")).session.goForward()
                result.success(null)
            }

            "reload" -> {
                tabOrThrow(argString("id")).session.reload()
                result.success(null)
            }

            "stop" -> {
                tabOrThrow(argString("id")).session.stop()
                result.success(null)
            }

            "evalActive" -> {
                val code = argString("code") ?: throw IllegalArgumentException("missing code")
                shieldCommand("eval", mapOf("code" to code)) { value, error ->
                    onMain {
                        if (error != null) result.error("eval", error, null)
                        else result.success(value?.toString())
                    }
                }
            }

            "shieldCommand" -> {
                val command = argString("command")
                    ?: throw IllegalArgumentException("missing command")
                val args = (call.argument<Any>("args") as? Map<String, Any?>) ?: emptyMap()
                applyNativeShieldSideEffects(command, args)
                shieldCommand(command, args) { value, error ->
                    onMain {
                        if (error != null) result.error("shield", error, null)
                        else result.success(jsonToMap(value))
                    }
                }
            }

            "clearSiteData" -> {
                val host = argString("host") ?: throw IllegalArgumentException("missing host")
                ensureRuntime().storageController
                    .clearDataFromHost(host, StorageController.ClearFlags.ALL)
                    .accept({ onMain { result.success(null) } },
                        { e -> onMain { result.error("storage", e?.message, null) } })
            }

            "clearAllData" -> {
                ensureRuntime().storageController
                    .clearData(StorageController.ClearFlags.ALL)
                    .accept({ onMain { result.success(null) } },
                        { e -> onMain { result.error("storage", e?.message, null) } })
            }

            "installAddon" -> {
                val url = argString("url") ?: throw IllegalArgumentException("missing url")
                ensureRuntime().webExtensionController.install(url)
                    .accept({ extension ->
                        if (extension != null) {
                            extension.setTabDelegate(ShieldTabDelegate)
                            onMain { result.success(addonMap(extension)) }
                        } else {
                            onMain { result.error("addons", "install returned nothing", null) }
                        }
                    }, { e -> onMain { result.error("addons", e?.message, null) } })
            }

            "installAddonFile" -> {
                val path = argString("path") ?: throw IllegalArgumentException("missing path")
                val file = File(path)
                if (!file.exists()) throw IllegalArgumentException("file not found: $path")
                ensureRuntime().webExtensionController.install(
                    Uri.fromFile(file).toString(),
                    WebExtensionController.INSTALLATION_METHOD_FROM_FILE
                ).accept({ extension ->
                    if (extension != null) {
                        extension.setTabDelegate(ShieldTabDelegate)
                        onMain { result.success(addonMap(extension)) }
                    } else {
                        onMain { result.error("addons", "install returned nothing", null) }
                    }
                }, { e -> onMain { result.error("addons", e?.message, null) } })
            }

            "listAddons" -> {
                ensureRuntime().webExtensionController.list().accept({ list ->
                    val addons = (list ?: emptyList())
                        .filter { it.id != SHIELD_ID }
                        .map { addonMap(it) }
                    onMain { result.success(addons) }
                }, { e -> onMain { result.error("addons", e?.message, null) } })
            }

            "setAddonEnabled" -> {
                val id = argString("id") ?: throw IllegalArgumentException("missing id")
                val enabled = argBool("enabled")
                withAddon(id, result) { extension ->
                    val controller = ensureRuntime().webExtensionController
                    val op = if (enabled) {
                        controller.enable(
                            extension, WebExtensionController.EnableSource.USER
                        )
                    } else {
                        controller.disable(
                            extension, WebExtensionController.EnableSource.USER
                        )
                    }
                    op.accept({ updated ->
                        onMain {
                            result.success(
                                if (updated != null) addonMap(updated) else null
                            )
                        }
                    }, { e -> onMain { result.error("addons", e?.message, null) } })
                }
            }

            "uninstallAddon" -> {
                val id = argString("id") ?: throw IllegalArgumentException("missing id")
                withAddon(id, result) { extension ->
                    ensureRuntime().webExtensionController.uninstall(extension)
                        .accept({ onMain { result.success(null) } },
                            { e -> onMain { result.error("addons", e?.message, null) } })
                }
            }

            "startDownload" -> {
                val id = argString("id") ?: ("dl-" + UUID.randomUUID().toString())
                val url = argString("url") ?: throw IllegalArgumentException("missing url")
                DownloadManager.startHttp(
                    id, url, argString("filename"),
                    argString("cookie"), argString("userAgent"), argString("referer")
                )
                result.success(mapOf("id" to id))
            }

            "pauseDownload" -> {
                val id = argString("id") ?: throw IllegalArgumentException("missing id")
                result.success(DownloadManager.pause(id))
            }

            "resumeDownload" -> {
                val id = argString("id") ?: throw IllegalArgumentException("missing id")
                result.success(DownloadManager.resume(id))
            }

            "cancelDownload" -> {
                val id = argString("id") ?: throw IllegalArgumentException("missing id")
                result.success(DownloadManager.cancel(id))
            }

            "pickFile" -> {
                val mime = argString("mime") ?: "*/*"
                pickFiles(mime, false) { uris ->
                    val uri = uris.firstOrNull()
                    if (uri == null) {
                        onMain { result.success(null) }
                        return@pickFiles
                    }
                    // Copy into cache so Dart gets a plain filesystem path.
                    Executors.newSingleThreadExecutor().execute {
                        try {
                            val context = appContext
                                ?: throw IllegalStateException("no context")
                            val name = queryDisplayName(context, uri) ?: "picked-file"
                            val dir = File(context.cacheDir, "picked").apply { mkdirs() }
                            val target = File(dir, name)
                            context.contentResolver.openInputStream(uri)?.use { input ->
                                target.outputStream().use { input.copyTo(it) }
                            } ?: throw IllegalStateException("cannot open picked file")
                            onMain { result.success(target.absolutePath) }
                        } catch (e: Exception) {
                            onMain { result.error("pickFile", e.message, null) }
                        }
                    }
                }
            }

            "shareText" -> {
                shareText(argString("text") ?: "")
                result.success(null)
            }

            "openExternal" -> {
                val url = argString("url") ?: throw IllegalArgumentException("missing url")
                openExternal(url)
                result.success(null)
            }

            "isDefaultBrowser" -> result.success(isDefaultBrowser())

            "requestDefaultBrowser" -> requestDefaultBrowser(result)

            "keystoreEncrypt" -> {
                val plain = argString("plain")
                    ?: throw IllegalArgumentException("missing plain")
                result.success(KeystoreCrypto.encrypt(plain))
            }

            "keystoreDecrypt" -> {
                val cipher = argString("cipher")
                    ?: throw IllegalArgumentException("missing cipher")
                result.success(KeystoreCrypto.decrypt(cipher))
            }

            "biometricAuth" -> biometricAuth(argString("title") ?: "Netline", result)

            "playMedia" -> {
                val path = argString("path") ?: throw IllegalArgumentException("missing path")
                val context = appContext ?: throw IllegalStateException("no context")
                MediaController.play(
                    context, path, argString("title") ?: "", argBool("isVideo")
                )
                result.success(null)
            }

            "pauseMedia" -> {
                MediaController.pause()
                result.success(null)
            }

            "stopMedia" -> {
                val context = appContext ?: throw IllegalStateException("no context")
                MediaController.stop(context)
                result.success(null)
            }

            "mediaState" -> result.success(MediaController.state())

            "saveToDownloads" -> {
                val path = argString("path") ?: throw IllegalArgumentException("missing path")
                val filename = argString("filename") ?: File(path).name
                Executors.newSingleThreadExecutor().execute {
                    try {
                        val saved = saveToPublicDownloads(File(path), filename)
                        onMain { result.success(saved) }
                    } catch (e: Exception) {
                        onMain { result.error("saveToDownloads", e.message, null) }
                    }
                }
            }

            else -> result.notImplemented()
        }
    }

    /**
     * Privacy preferences that live in GeckoRuntimeSettings (not reachable
     * from the extension) are applied natively; the same command is still
     * forwarded to the shield for the browser.privacy side.
     */
    private fun applyNativeShieldSideEffects(command: String, args: Map<String, Any?>) {
        try {
            when (command) {
                "setPrivacyPrefs" -> {
                    val settings = ensureRuntime().settings
                    (args["doh"] as? Boolean)?.let { doh ->
                        settings.setTrustedRecursiveResolverMode(
                            if (doh) GeckoRuntimeSettings.TRR_MODE_FIRST
                            else GeckoRuntimeSettings.TRR_MODE_OFF
                        )
                    }
                    (args["dohUri"] as? String)?.takeIf { it.isNotBlank() }?.let {
                        settings.setTrustedRecursiveResolverUri(it)
                    }
                    (args["gpc"] as? Boolean)?.let { settings.setGlobalPrivacyControl(it) }
                    (args["resistFingerprint"] as? Boolean)?.let {
                        settings.setFingerprintingProtection(it)
                        settings.setFingerprintingProtectionPrivateBrowsing(it)
                    }
                    (args["httpsUpgrade"] as? Boolean)?.let { upgrade ->
                        settings.setAllowInsecureConnections(
                            if (upgrade) GeckoRuntimeSettings.HTTPS_ONLY_PRIVATE
                            else GeckoRuntimeSettings.ALLOW_ALL
                        )
                    }
                    (args["stripQuery"] as? Boolean)?.let { strip ->
                        settings.contentBlocking.setQueryParameterStrippingEnabled(strip)
                        settings.contentBlocking
                            .setQueryParameterStrippingPrivateBrowsingEnabled(strip)
                    }
                }
                "setProxy" -> {
                    // Mirror the shield proxy state into the download
                    // manager so HttpURLConnection downloads do not bypass
                    // the VPN (stream downloads already inherit it).
                    val enabled = args["enabled"] as? Boolean ?: false
                    DownloadManager.socksProxy = if (enabled) {
                        java.net.InetSocketAddress(
                            (args["host"] as? String) ?: "127.0.0.1",
                            (args["port"] as? Number)?.toInt() ?: 10808
                        )
                    } else {
                        null
                    }
                }
                "setDarkMode" -> {
                    val dark = args["enabled"] as? Boolean ?: args["dark"] as? Boolean
                    if (dark != null) {
                        ensureRuntime().settings.setPreferredColorScheme(
                            if (dark) GeckoRuntimeSettings.COLOR_SCHEME_DARK
                            else GeckoRuntimeSettings.COLOR_SCHEME_SYSTEM
                        )
                    }
                }
            }
        } catch (e: Exception) {
            // Native side is best-effort; the shield still receives the command.
        }
    }

    // ------------------------------------------------------------------
    // Default browser / biometric / files
    // ------------------------------------------------------------------

    private fun isDefaultBrowser(): Boolean {
        val context = appContext ?: return false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val roleManager = context.getSystemService(RoleManager::class.java)
            if (roleManager != null && roleManager.isRoleAvailable(RoleManager.ROLE_BROWSER)) {
                return roleManager.isRoleHeld(RoleManager.ROLE_BROWSER)
            }
        }
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse("https://example.com"))
        val resolved = context.packageManager
            .resolveActivity(intent, PackageManager.MATCH_DEFAULT_ONLY)
        return resolved?.activityInfo?.packageName == context.packageName
    }

    private fun requestDefaultBrowser(result: MethodChannel.Result) {
        val context = appContext
        if (context == null) {
            result.success(false)
            return
        }
        if (isDefaultBrowser()) {
            result.success(true)
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val roleManager = context.getSystemService(RoleManager::class.java)
            if (roleManager != null && roleManager.isRoleAvailable(RoleManager.ROLE_BROWSER)) {
                val intent = roleManager.createRequestRoleIntent(RoleManager.ROLE_BROWSER)
                startActivityForResult(intent) { _, _ ->
                    onMain { result.success(isDefaultBrowser()) }
                }
                return
            }
        }
        // Pre-Android-10 fallback: open the default-apps settings screen.
        startActivityForResult(
            Intent(Settings.ACTION_MANAGE_DEFAULT_APPS_SETTINGS)
        ) { _, _ ->
            onMain { result.success(isDefaultBrowser()) }
        }
    }

    private fun biometricAuth(title: String, result: MethodChannel.Result) {
        val activity = currentActivity() as? FragmentActivity
        if (activity == null) {
            result.error("biometric", "activity is not a FragmentActivity", null)
            return
        }
        val authenticators = BiometricManager.Authenticators.BIOMETRIC_WEAK or
            BiometricManager.Authenticators.DEVICE_CREDENTIAL
        val canAuthenticate = BiometricManager.from(activity).canAuthenticate(authenticators)
        if (canAuthenticate != BiometricManager.BIOMETRIC_SUCCESS) {
            result.error(
                "biometric",
                "biometric/device credential unavailable (code $canAuthenticate)",
                null
            )
            return
        }
        onMain {
            val prompt = BiometricPrompt(
                activity,
                ContextCompat.getMainExecutor(activity),
                object : BiometricPrompt.AuthenticationCallback() {
                    override fun onAuthenticationSucceeded(
                        authResult: BiometricPrompt.AuthenticationResult
                    ) {
                        result.success(true)
                    }

                    override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                        result.success(false)
                    }

                    override fun onAuthenticationFailed() {
                        // Single failed attempt; prompt stays open.
                    }
                }
            )
            val info = BiometricPrompt.PromptInfo.Builder()
                .setTitle(title)
                .setAllowedAuthenticators(authenticators)
                .build()
            prompt.authenticate(info)
        }
    }

    private fun queryDisplayName(context: Context, uri: Uri): String? {
        context.contentResolver.query(uri, null, null, null, null)?.use { cursor ->
            val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
            if (index >= 0 && cursor.moveToFirst()) return cursor.getString(index)
        }
        return uri.lastPathSegment
    }

    private fun saveToPublicDownloads(source: File, filename: String): String {
        val context = appContext ?: throw IllegalStateException("no context")
        if (!source.exists()) throw IllegalArgumentException("file not found: ${source.path}")
        val safeName = DownloadManager.sanitizeFilename(filename, "", null)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = context.contentResolver
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, safeName)
                put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("MediaStore insert failed")
            resolver.openOutputStream(uri)?.use { out ->
                source.inputStream().use { it.copyTo(out) }
            } ?: throw IllegalStateException("cannot open Downloads entry")
            values.clear()
            values.put(MediaStore.Downloads.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
            return uri.toString()
        }
        @Suppress("DEPRECATION")
        val dir = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
        if (!dir.exists()) dir.mkdirs()
        var target = File(dir, safeName)
        var i = 1
        while (target.exists()) {
            target = File(dir, "${safeName.substringBeforeLast('.')} ($i).${safeName.substringAfterLast('.', "")}")
            i++
        }
        source.copyTo(target)
        return target.absolutePath
    }

    // ------------------------------------------------------------------
    // FlutterPlugin / PlatformView plumbing
    // ------------------------------------------------------------------

    private class EngineFlutterPlugin : FlutterPlugin, ActivityAware,
        PluginRegistry.ActivityResultListener,
        PluginRegistry.RequestPermissionsResultListener {

        override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {}

        override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {}

        override fun onAttachedToActivity(binding: ActivityPluginBinding) {
            activityRef = WeakReference(binding.activity)
            appContext = binding.activity.applicationContext
            binding.addActivityResultListener(this)
            binding.addRequestPermissionsResultListener(this)
        }

        override fun onDetachedFromActivityForConfigChanges() {}

        override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
            onAttachedToActivity(binding)
        }

        override fun onDetachedFromActivity() {}

        override fun onActivityResult(
            requestCode: Int,
            resultCode: Int,
            data: Intent?
        ): Boolean {
            val callback = activityResultCallbacks.remove(requestCode) ?: return false
            callback(resultCode, data)
            return true
        }

        override fun onRequestPermissionsResult(
            requestCode: Int,
            permissions: Array<out String>,
            grantResults: IntArray
        ): Boolean {
            val callback = permissionCallbacks.remove(requestCode) ?: return false
            callback(
                grantResults.isNotEmpty() &&
                    grantResults.all { it == PackageManager.PERMISSION_GRANTED }
            )
            return true
        }
    }

    private class GeckoViewFactory :
        PlatformViewFactory(StandardMessageCodec.INSTANCE) {

        override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
            val tabId = (args as? Map<*, *>)?.get("tabId")?.toString() ?: ""
            return GeckoPlatformView(context, tabId)
        }
    }

    private class GeckoPlatformView(context: Context, tabId: String) : PlatformView {
        private val geckoView = GeckoView(context)

        init {
            val tab = tabs[tabId] ?: if (tabId.isNotBlank()) {
                createTabInternal(tabId, false, null)
            } else null
            if (tab != null) geckoView.setSession(tab.session)
        }

        override fun getView(): View = geckoView

        override fun dispose() {
            // Release the view only; the session (tab) stays alive so Dart
            // can re-attach it when the tab becomes visible again.
            try { geckoView.releaseSession() } catch (e: Exception) { /* ignore */ }
        }
    }
}
