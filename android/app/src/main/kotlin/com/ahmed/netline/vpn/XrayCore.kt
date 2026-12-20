package com.ahmed.netline.vpn

import android.content.Context
import android.os.Handler
import android.os.Looper
import libv2ray.CoreCallbackHandler
import libv2ray.CoreController
import libv2ray.Libv2ray
import java.io.File
import java.util.concurrent.Executors

/**
 * Owns the native Xray core (AndroidLibXrayLite `libv2ray.aar`, see
 * docs/vpn.md for provenance, licence and the javap-verified API).
 *
 * One core instance for the whole app process. The config JSON handed in
 * from Dart contains the user's credential: it is kept only in memory,
 * never written to disk, never logged, and cleared on stop.
 */
object XrayCore {

    const val SOCKS_HOST = "127.0.0.1"
    const val SOCKS_PORT = 10808

    /** Receives status/log/error event maps for the Dart EventChannel. */
    @Volatile
    var eventListener: ((Map<String, Any?>) -> Unit)? = null

    @Volatile
    var mode: String = "browser"
        private set

    @Volatile
    private var controller: CoreController? = null

    @Volatile
    private var envReady = false

    // Pending start request, consumed by NetlineVpnService. Kept in memory
    // (same process) instead of an Intent extra so the credential inside
    // the config never travels through the Android intent system.
    @Volatile
    var pendingConfigJson: String? = null

    @Volatile
    var pendingMode: String = "browser"

    /** Completed by the service once the core is up or has failed. */
    @Volatile
    var pendingStartCallback: ((ok: Boolean, error: String?) -> Unit)? = null

    private val mainHandler = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor { r ->
        Thread(r, "netline-xray").apply { isDaemon = true }
    }

    fun runOnWorker(block: () -> Unit) = worker.execute(block)

    val isRunning: Boolean
        get() = try {
            controller?.isRunning == true
        } catch (t: Throwable) {
            false
        }

    fun coreVersion(): String = try {
        Libv2ray.checkVersionX()
    } catch (t: Throwable) {
        "unavailable: ${t.javaClass.simpleName}"
    }

    @Synchronized
    private fun ensureController(context: Context): CoreController {
        controller?.let { return it }
        if (!envReady) {
            val dir = File(context.filesDir, "xray")
            if (!dir.exists()) dir.mkdirs()
            // envPath = asset/cert directory; key = optional XUDP base key
            // (empty: Xray generates one). Signature verified with javap
            // against libv2ray.aar v26.12.11; semantics from the matching
            // libv2ray_main.go source at the same tag.
            Libv2ray.initCoreEnv(dir.absolutePath, "")
            envReady = true
        }
        val created = Libv2ray.newCoreController(object : CoreCallbackHandler {
            override fun startup(): Long {
                emitStatus(true, "core started")
                return 0
            }

            override fun shutdown(): Long {
                emitStatus(false, "core stopped")
                return 0
            }

            override fun onEmitStatus(code: Long, message: String?): Long {
                if (!message.isNullOrBlank()) emitLog(message)
                return 0
            }
        })
        controller = created
        return created
    }

    /**
     * Starts the core with [configJson]. [tunFd] is the VpnService TUN
     * descriptor in device mode, 0 in browser (SOCKS-only) mode — the
     * library passes it to Xray's TUN inbound via `xray.tun.fd`.
     * Blocking: call from a worker thread. Throws on failure.
     */
    fun startBlocking(context: Context, configJson: String, startMode: String, tunFd: Int) {
        val core = ensureController(context)
        if (core.isRunning) {
            core.stopLoop()
        }
        mode = startMode
        emitLog("starting Xray core (mode=$startMode, socks=$SOCKS_HOST:$SOCKS_PORT)")
        core.startLoop(configJson, tunFd)
        if (!core.isRunning) {
            throw IllegalStateException("Xray core did not start")
        }
        emitLog("Xray core running (${coreVersion()})")
        emitStatus(true, "running")
    }

    /** Blocking stop; safe to call when already stopped. */
    fun stopBlocking() {
        val core = controller ?: return
        try {
            if (core.isRunning) core.stopLoop()
        } catch (t: Throwable) {
            emitLog("core stop error: ${scrub(t.message ?: t.javaClass.simpleName)}")
        }
        pendingConfigJson = null
        emitStatus(false, "stopped")
    }

    fun statusMap(): Map<String, Any?> = mapOf(
        "running" to isRunning,
        "mode" to mode,
        "coreVersion" to coreVersion(),
        "socksHost" to SOCKS_HOST,
        "socksPort" to SOCKS_PORT
    )

    fun emitStatus(running: Boolean, message: String) {
        emit(
            mapOf(
                "type" to "status",
                "running" to running,
                "mode" to mode,
                "message" to scrub(message),
                "ts" to System.currentTimeMillis()
            )
        )
    }

    fun emitLog(message: String) {
        emit(
            mapOf(
                "type" to "log",
                "message" to scrub(message),
                "ts" to System.currentTimeMillis()
            )
        )
    }

    fun emitError(message: String) {
        emit(
            mapOf(
                "type" to "error",
                "message" to scrub(message),
                "ts" to System.currentTimeMillis()
            )
        )
    }

    private fun emit(event: Map<String, Any?>) {
        val listener = eventListener ?: return
        if (Looper.myLooper() == Looper.getMainLooper()) {
            listener(event)
        } else {
            mainHandler.post { listener(event) }
        }
    }

    private val uuidPattern = Regex(
        "[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}"
    )
    private val linkPattern = Regex("(vmess|vless|trojan|ss)://\\S+", RegexOption.IGNORE_CASE)

    /** No credential-shaped text ever reaches Dart logs or logcat. */
    fun scrub(text: String): String =
        text.replace(linkPattern, "[link hidden]").replace(uuidPattern, "[uuid hidden]")
}
