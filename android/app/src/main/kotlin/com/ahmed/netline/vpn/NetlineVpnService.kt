package com.ahmed.netline.vpn

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor
import org.json.JSONObject

/**
 * Foreground service hosting the Xray core in both modes.
 *
 * - browser mode: no TUN is established; the core only opens the loopback
 *   SOCKS5 inbound and Gecko is pointed at it via the shield extension.
 *   The service exists so Android does not kill the core in background.
 * - device mode: a real Android VPN (TUN) is established and its file
 *   descriptor is handed to Xray's TUN inbound, so every other app's
 *   traffic goes through the user's server. Netline's own package is
 *   excluded from the VPN — otherwise the core's outbound sockets would
 *   loop back into the TUN. The browser inside Netline is covered by the
 *   SOCKS inbound + shield proxy at the same time (config carries both
 *   inbounds; see docs/vpn.md).
 *
 * Manifest entry is the coordinator's job; exact XML is in docs/vpn.md.
 * Class: com.ahmed.netline.vpn.NetlineVpnService
 */
class NetlineVpnService : VpnService() {

    private var tunInterface: ParcelFileDescriptor? = null

    @Volatile
    private var activeMode: String = "browser"

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                stopEverything("stopped by user")
                return START_NOT_STICKY
            }
            ACTION_START, null -> {
                val configJson = XrayCore.pendingConfigJson
                val mode = XrayCore.pendingMode
                if (configJson.isNullOrBlank()) {
                    // Process was restarted without a pending request; there
                    // is nothing honest to run.
                    stopSelf()
                    return START_NOT_STICKY
                }
                activeMode = mode
                startForegroundWithNotification(mode)
                XrayCore.runOnWorker {
                    try {
                        val tunFd = if (mode == "device") {
                            establishTun(configJson)
                        } else {
                            closeTun()
                            0
                        }
                        XrayCore.startBlocking(this, configJson, mode, tunFd)
                        XrayCore.pendingConfigJson = null
                        completePendingStart(true, null)
                    } catch (t: Throwable) {
                        val message = XrayCore.scrub(
                            t.message ?: t.javaClass.simpleName
                        )
                        XrayCore.emitError("start failed: $message")
                        XrayCore.pendingConfigJson = null
                        completePendingStart(false, message)
                        closeTun()
                        stopForeground(STOP_FOREGROUND_REMOVE)
                        stopSelf()
                    }
                }
                return START_NOT_STICKY
            }
            else -> return START_NOT_STICKY
        }
    }

    override fun onRevoke() {
        // User (or another VPN app) revoked us: fail closed and tell Dart,
        // which applies the kill switch to browser traffic if enabled.
        XrayCore.emitError("VPN revoked by system/user")
        stopEverything("revoked")
        super.onRevoke()
    }

    override fun onDestroy() {
        XrayCore.runOnWorker {
            XrayCore.stopBlocking()
            closeTun()
        }
        super.onDestroy()
    }

    private fun completePendingStart(ok: Boolean, error: String?) {
        val callback = XrayCore.pendingStartCallback
        XrayCore.pendingStartCallback = null
        callback?.invoke(ok, error)
    }

    private fun stopEverything(reason: String) {
        XrayCore.runOnWorker {
            XrayCore.stopBlocking()
            closeTun()
            XrayCore.emitStatus(false, reason)
        }
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun closeTun() {
        try {
            tunInterface?.close()
        } catch (_: Throwable) {
            // already closed
        }
        tunInterface = null
    }

    /**
     * Builds the TUN interface. DNS servers for the builder are read from
     * the config's dns.servers (plain IPs only; a DoH choice falls back to
     * 1.1.1.1 as the *destination* address — the actual resolution still
     * happens inside Xray's DNS module via the port-53 routing rule).
     */
    private fun establishTun(configJson: String): Int {
        closeTun()
        val builder = Builder()
            .setSession("Netline")
            .setMtu(1500)
            .addAddress("172.19.0.1", 30)
            .addRoute("0.0.0.0", 0)
            // IPv6 is routed into the TUN too so it cannot leak around the
            // tunnel on dual-stack networks; if the server has no IPv6,
            // v6 connections fail instead of going direct.
            .addAddress("fdfe:dcba:9876::1", 126)
            .addRoute("::", 0)
        // The core's own sockets must bypass the TUN (loop prevention).
        // Consequence, documented in UI/docs: Netline itself is not in the
        // device VPN; its browser traffic uses the SOCKS inbound instead.
        try {
            builder.addDisallowedApplication(packageName)
        } catch (_: Throwable) {
            // Package always exists; ignore defensively.
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            builder.setMetered(false)
        }
        val dnsServers = plainIpDnsServers(configJson)
        if (dnsServers.isEmpty()) {
            builder.addDnsServer("1.1.1.1")
        } else {
            dnsServers.forEach { builder.addDnsServer(it) }
        }
        val established = builder.establish()
            ?: throw IllegalStateException(
                "VPN interface could not be established (consent missing or another VPN active)"
            )
        tunInterface = established
        XrayCore.emitLog("device VPN interface established")
        return established.fd
    }

    private fun plainIpDnsServers(configJson: String): List<String> {
        return try {
            val servers = JSONObject(configJson)
                .optJSONObject("dns")
                ?.optJSONArray("servers")
                ?: return emptyList()
            val out = mutableListOf<String>()
            for (i in 0 until servers.length()) {
                val value = servers.optString(i).trim()
                if (value.matches(Regex("\\d{1,3}(\\.\\d{1,3}){3}")) ||
                    value.contains(':') && !value.contains('/')
                ) {
                    out.add(value)
                }
            }
            out
        } catch (_: Throwable) {
            emptyList()
        }
    }

    private fun startForegroundWithNotification(mode: String) {
        val manager = getSystemService(NotificationManager::class.java)
        if (manager.getNotificationChannel(CHANNEL_ID) == null) {
            manager.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_ID,
                    "Netline VPN / Proxy",
                    NotificationManager.IMPORTANCE_LOW
                ).apply {
                    description = "Shown while the Xray core is running"
                    setShowBadge(false)
                }
            )
        }
        val stopIntent = Intent(this, NetlineVpnService::class.java)
            .setAction(ACTION_STOP)
        val stopPending = PendingIntent.getService(
            this,
            1,
            stopIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val openIntent = packageManager.getLaunchIntentForPackage(packageName)
        val openPending = openIntent?.let {
            PendingIntent.getActivity(
                this,
                0,
                it,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
        }
        val iconRes = resources.getIdentifier("ic_launcher", "mipmap", packageName)
            .takeIf { it != 0 } ?: android.R.drawable.sym_def_app_icon
        val notification: Notification = Notification.Builder(this, CHANNEL_ID)
            .setSmallIcon(iconRes)
            .setContentTitle(
                if (mode == "device") "Netline VPN is on" else "Netline proxy is on"
            )
            .setContentText(
                if (mode == "device") {
                    "Device traffic goes through your server"
                } else {
                    "Browser traffic goes through your server (SOCKS ${XrayCore.SOCKS_PORT})"
                }
            )
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .apply { if (openPending != null) setContentIntent(openPending) }
            .addAction(
                Notification.Action.Builder(null, "Stop", stopPending).build()
            )
            .build()
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    companion object {
        const val ACTION_START = "com.ahmed.netline.vpn.START"
        const val ACTION_STOP = "com.ahmed.netline.vpn.STOP"
        private const val CHANNEL_ID = "netline_vpn"
        private const val NOTIFICATION_ID = 0x4E56 // "NV"
    }
}
