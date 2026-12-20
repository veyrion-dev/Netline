package com.ahmed.netline.vpn

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.VpnService
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import java.lang.ref.WeakReference
import java.net.InetSocketAddress
import java.net.Socket
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger

/**
 * Dart bridge for the V2Ray/Xray client.
 *
 * MethodChannel `netline/vpn`:
 *  - start {configJson: String, mode: "browser"|"device"} -> status map
 *  - stop {} -> status map
 *  - status {} -> {running, mode, coreVersion, socksHost, socksPort}
 *  - ping {host: String, port: Int} -> {ms: Int, host, port}
 *    (real TCP connect timing, direct — not through the tunnel)
 * EventChannel `netline/vpn_events`: maps with `type` =
 * status | log | error (see XrayCore). No credential ever crosses back.
 *
 * The coordinator registers this in MainActivity next to EnginePlugin:
 *   VpnPlugin.register(flutterEngine, this)
 */
object VpnPlugin {

    private var activityRef: WeakReference<Activity>? = null
    private var appContext: Context? = null
    private var eventSink: EventChannel.EventSink? = null
    private val pendingEvents = ArrayDeque<Map<String, Any?>>()
    private val mainHandler = Handler(Looper.getMainLooper())

    private val requestCodeCounter = AtomicInteger(0x5650) // "VP"
    private val activityResultCallbacks =
        ConcurrentHashMap<Int, (Int, Intent?) -> Unit>()

    @JvmStatic
    fun register(flutterEngine: FlutterEngine, activity: Activity) {
        activityRef = WeakReference(activity)
        appContext = activity.applicationContext
        flutterEngine.plugins.add(VpnFlutterPlugin())
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MethodChannel(messenger, "netline/vpn").setMethodCallHandler { call, result ->
            handleMethod(call, result)
        }
        EventChannel(messenger, "netline/vpn_events").setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, sink: EventChannel.EventSink?) {
                    eventSink = sink
                    val queued = synchronized(pendingEvents) {
                        val copy = pendingEvents.toList()
                        pendingEvents.clear()
                        copy
                    }
                    queued.forEach { sink?.success(it) }
                    sink?.success(
                        mapOf(
                            "type" to "status",
                            "running" to XrayCore.isRunning,
                            "mode" to XrayCore.mode,
                            "message" to "listener attached",
                            "ts" to System.currentTimeMillis()
                        )
                    )
                }

                override fun onCancel(arguments: Any?) {
                    eventSink = null
                }
            }
        )
        XrayCore.eventListener = { event -> emit(event) }
    }

    private fun emit(event: Map<String, Any?>) {
        mainHandler.post {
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

    private fun reply(result: MethodChannel.Result, value: Any?) {
        mainHandler.post { result.success(value) }
    }

    private fun replyError(result: MethodChannel.Result, code: String, message: String) {
        mainHandler.post { result.error(code, XrayCore.scrub(message), null) }
    }

    private fun handleMethod(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "status" -> reply(result, XrayCore.statusMap())
            "start" -> start(call, result)
            "stop" -> stop(result)
            "ping" -> ping(call, result)
            else -> mainHandler.post { result.notImplemented() }
        }
    }

    private fun start(call: MethodCall, result: MethodChannel.Result) {
        val configJson = call.argument<String>("configJson")
        val mode = call.argument<String>("mode") ?: "browser"
        if (configJson.isNullOrBlank()) {
            replyError(result, "bad_args", "configJson is empty")
            return
        }
        if (mode != "browser" && mode != "device") {
            replyError(result, "bad_args", "unknown mode: $mode")
            return
        }
        val context = appContext
        if (context == null) {
            replyError(result, "no_context", "plugin not attached to an activity yet")
            return
        }
        if (mode == "device") {
            val consentIntent = try {
                VpnService.prepare(context)
            } catch (t: Throwable) {
                replyError(result, "vpn_prepare_failed", t.message ?: "prepare failed")
                return
            }
            if (consentIntent != null) {
                val activity = activityRef?.get()
                if (activity == null) {
                    replyError(result, "no_activity", "no activity for VPN consent")
                    return
                }
                val code = requestCodeCounter.incrementAndGet()
                activityResultCallbacks[code] = { resultCode, _ ->
                    if (resultCode == Activity.RESULT_OK) {
                        launchService(context, configJson, mode, result)
                    } else {
                        replyError(
                            result,
                            "vpn_consent_denied",
                            "VPN permission was not granted"
                        )
                    }
                }
                try {
                    activity.startActivityForResult(consentIntent, code)
                } catch (t: Throwable) {
                    activityResultCallbacks.remove(code)
                    replyError(result, "vpn_consent_failed", t.message ?: "consent failed")
                }
                return
            }
        }
        launchService(context, configJson, mode, result)
    }

    private fun launchService(
        context: Context,
        configJson: String,
        mode: String,
        result: MethodChannel.Result
    ) {
        XrayCore.pendingConfigJson = configJson
        XrayCore.pendingMode = mode
        XrayCore.pendingStartCallback = { ok, error ->
            if (ok) {
                reply(result, XrayCore.statusMap())
            } else {
                replyError(result, "core_start_failed", error ?: "core failed to start")
            }
        }
        val intent = Intent(context, NetlineVpnService::class.java)
            .setAction(NetlineVpnService.ACTION_START)
        try {
            context.startForegroundService(intent)
        } catch (t: Throwable) {
            XrayCore.pendingConfigJson = null
            XrayCore.pendingStartCallback = null
            replyError(
                result,
                "service_start_failed",
                (t.message ?: t.javaClass.simpleName) +
                    " (is NetlineVpnService declared in the manifest?)"
            )
        }
    }

    private fun stop(result: MethodChannel.Result) {
        val context = appContext
        if (context == null) {
            replyError(result, "no_context", "plugin not attached yet")
            return
        }
        // Ask the service to stop (it owns the TUN + notification). If the
        // service is not running this still reaches onStartCommand, which
        // stops the core and itself.
        val intent = Intent(context, NetlineVpnService::class.java)
            .setAction(NetlineVpnService.ACTION_STOP)
        try {
            context.startService(intent)
        } catch (_: Throwable) {
            XrayCore.runOnWorker { XrayCore.stopBlocking() }
        }
        // Give the worker a moment so the returned status is truthful.
        XrayCore.runOnWorker {
            var waited = 0
            while (XrayCore.isRunning && waited < 3000) {
                Thread.sleep(50)
                waited += 50
            }
            reply(result, XrayCore.statusMap())
        }
    }

    private fun ping(call: MethodCall, result: MethodChannel.Result) {
        val host = call.argument<String>("host")?.trim().orEmpty()
        val port = call.argument<Int>("port") ?: 0
        if (host.isEmpty() || port !in 1..65535) {
            replyError(result, "bad_args", "ping needs host and port 1..65535")
            return
        }
        XrayCore.runOnWorker {
            val started = System.nanoTime()
            try {
                Socket().use { socket ->
                    socket.connect(InetSocketAddress(host, port), 5000)
                }
                val ms = ((System.nanoTime() - started) / 1_000_000).toInt()
                reply(result, mapOf("ms" to ms, "host" to host, "port" to port))
            } catch (t: Throwable) {
                replyError(
                    result,
                    "ping_failed",
                    t.message ?: t.javaClass.simpleName
                )
            }
        }
    }

    private class VpnFlutterPlugin : FlutterPlugin, ActivityAware,
        PluginRegistry.ActivityResultListener {

        override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {}

        override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {}

        override fun onAttachedToActivity(binding: ActivityPluginBinding) {
            activityRef = WeakReference(binding.activity)
            appContext = binding.activity.applicationContext
            binding.addActivityResultListener(this)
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
    }
}
