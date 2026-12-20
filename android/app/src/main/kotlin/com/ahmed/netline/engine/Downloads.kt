package com.ahmed.netline.engine

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Environment
import android.os.IBinder
import android.webkit.MimeTypeMap
import java.io.File
import java.io.FileOutputStream
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.InetSocketAddress
import java.net.Proxy
import java.net.URL
import java.net.URLDecoder
import java.util.concurrent.ConcurrentHashMap
import kotlin.concurrent.thread

/**
 * Download manager.
 *
 * Two sources:
 *  - [startHttp]: plain HttpURLConnection download with Range-based pause/resume.
 *  - [startStream]: body stream handed over by GeckoView's
 *    ContentDelegate.onExternalResponse (already authenticated by the session).
 *    Pause suspends reading; resume continues the same stream. If the stream
 *    dies while paused the download errors and can be restarted from the URL.
 *
 * Progress is reported through [EnginePlugin.emit] events and a foreground
 * [DownloadService] notification (dataSync type, declared in the manifest).
 */
internal object DownloadManager {

    class Task(
        val id: String,
        val url: String,
        var filename: String,
        val cookie: String?,
        val userAgent: String?,
        val referer: String?,
        val stream: InputStream?,
        val streamTotal: Long
    ) {
        @Volatile var paused = false
        @Volatile var cancelled = false
        @Volatile var running = false
        @Volatile var downloaded: Long = 0
        @Volatile var total: Long = streamTotal
        var partFile: File? = null
    }

    private val tasks = ConcurrentHashMap<String, Task>()
    @Volatile private var appContext: Context? = null

    /**
     * SOCKS proxy for HttpURLConnection downloads, mirroring the shield's
     * setProxy state (VPN). Without this, startDownload traffic would
     * bypass the VPN while page traffic goes through it. When the kill
     * switch points this at a dead port, downloads fail closed too.
     * Stream downloads from GeckoView already inherit the browser proxy.
     */
    @Volatile var socksProxy: InetSocketAddress? = null

    fun init(context: Context) {
        appContext = context.applicationContext
    }

    private fun downloadsDir(): File {
        val ctx = appContext ?: throw IllegalStateException("DownloadManager not initialised")
        // App-specific external Downloads dir: no storage permission needed,
        // visible to the user in Files > Android/data/.../files/Download.
        // saveToDownloads() copies a finished file to the public Downloads.
        val dir = ctx.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS)
            ?: File(ctx.filesDir, "downloads")
        if (!dir.exists()) dir.mkdirs()
        return dir
    }

    fun sanitizeFilename(name: String?, url: String, contentType: String?): String {
        var candidate = name?.trim().orEmpty()
        if (candidate.isEmpty()) {
            val path = try { URL(url).path } catch (e: Exception) { "" }
            candidate = path.substringAfterLast('/').substringBefore('?')
            candidate = try {
                URLDecoder.decode(candidate, "UTF-8")
            } catch (e: Exception) {
                candidate
            }
        }
        candidate = candidate.replace(Regex("[\\\\/:*?\"<>|\\u0000-\\u001F]"), "_").trim()
        if (candidate.isEmpty() || candidate == "." || candidate == "..") candidate = "download"
        if (!candidate.contains('.') && contentType != null) {
            val ext = MimeTypeMap.getSingleton()
                .getExtensionFromMimeType(contentType.substringBefore(';').trim())
            if (!ext.isNullOrEmpty()) candidate = "$candidate.$ext"
        }
        return candidate
    }

    fun filenameFromContentDisposition(header: String?): String? {
        if (header.isNullOrBlank()) return null
        // filename*=UTF-8''name%20x  |  filename="name"  |  filename=name
        Regex("""filename\*\s*=\s*[^']*'[^']*'([^;]+)""", RegexOption.IGNORE_CASE)
            .find(header)?.let {
                return try {
                    URLDecoder.decode(it.groupValues[1].trim().trim('"'), "UTF-8")
                } catch (e: Exception) {
                    it.groupValues[1].trim().trim('"')
                }
            }
        Regex("""filename\s*=\s*"([^"]+)"""", RegexOption.IGNORE_CASE)
            .find(header)?.let { return it.groupValues[1] }
        Regex("""filename\s*=\s*([^;]+)""", RegexOption.IGNORE_CASE)
            .find(header)?.let { return it.groupValues[1].trim().trim('"') }
        return null
    }

    private fun uniqueFile(dir: File, filename: String): File {
        var file = File(dir, filename)
        if (!file.exists()) return file
        val base = filename.substringBeforeLast('.', filename)
        val ext = filename.substringAfterLast('.', "")
        var i = 1
        while (file.exists()) {
            file = File(dir, if (ext.isEmpty()) "$base ($i)" else "$base ($i).$ext")
            i++
        }
        return file
    }

    fun startHttp(
        id: String, url: String, filename: String?,
        cookie: String?, userAgent: String?, referer: String?
    ) {
        val task = Task(
            id, url, sanitizeFilename(filename, url, null),
            cookie, userAgent, referer, null, -1
        )
        tasks[id] = task
        runTask(task)
    }

    fun startStream(id: String, url: String, filename: String, total: Long, stream: InputStream) {
        val task = Task(id, url, sanitizeFilename(filename, url, null), null, null, null, stream, total)
        tasks[id] = task
        runTask(task)
    }

    fun pause(id: String): Boolean {
        val task = tasks[id] ?: return false
        task.paused = true
        return true
    }

    fun resume(id: String): Boolean {
        val task = tasks[id] ?: return false
        if (task.running) {
            task.paused = false
            return true
        }
        task.paused = false
        task.cancelled = false
        runTask(task)
        return true
    }

    fun cancel(id: String): Boolean {
        val task = tasks.remove(id) ?: return false
        task.cancelled = true
        task.paused = false
        try { task.stream?.close() } catch (e: Exception) { /* ignore */ }
        task.partFile?.delete()
        updateService()
        return true
    }

    fun activeCount(): Int = tasks.values.count { it.running || it.paused }

    fun summary(): String {
        val active = tasks.values.filter { it.running || it.paused }
        if (active.isEmpty()) return "Netline downloads"
        val first = active.first()
        val pct = if (first.total > 0) (first.downloaded * 100 / first.total).toInt() else -1
        return if (pct >= 0) "${first.filename} — $pct%" else first.filename
    }

    fun progressPercent(): Int {
        val active = tasks.values.firstOrNull { it.running || it.paused } ?: return -1
        return if (active.total > 0) (active.downloaded * 100 / active.total).toInt() else -1
    }

    private fun updateService() {
        val ctx = appContext ?: return
        val intent = Intent(ctx, DownloadService::class.java)
        try {
            if (activeCount() > 0) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    ctx.startForegroundService(intent)
                } else {
                    ctx.startService(intent)
                }
            } else {
                ctx.stopService(intent)
            }
        } catch (e: Exception) {
            // Foreground-service start can be refused from background on
            // Android 12+; the download itself still runs in-process.
        }
    }

    private fun runTask(task: Task) {
        if (task.running) return
        task.running = true
        updateService()
        thread(name = "netline-download-${task.id}", isDaemon = true) {
            try {
                if (task.stream != null) runStream(task) else runHttp(task)
            } catch (e: Exception) {
                if (!task.cancelled) {
                    EnginePlugin.emit(
                        mapOf(
                            "type" to "downloadError", "tabId" to "",
                            "id" to task.id, "message" to (e.message ?: e.toString())
                        )
                    )
                }
            } finally {
                task.running = false
                if (!task.paused) tasks.remove(task.id)
                updateService()
            }
        }
    }

    private fun emitStarted(task: Task) {
        EnginePlugin.emit(
            mapOf(
                "type" to "downloadStarted", "tabId" to "",
                "id" to task.id, "url" to task.url,
                "filename" to task.filename, "total" to task.total
            )
        )
    }

    private fun emitProgress(task: Task, speedBps: Long) {
        EnginePlugin.emit(
            mapOf(
                "type" to "downloadProgress", "tabId" to "",
                "id" to task.id, "downloaded" to task.downloaded,
                "total" to task.total, "speedBps" to speedBps,
                "paused" to task.paused
            )
        )
        DownloadService.refresh()
    }

    private fun finish(task: Task, part: File) {
        val dir = downloadsDir()
        val target = uniqueFile(dir, task.filename)
        if (!part.renameTo(target)) {
            part.copyTo(target, overwrite = true)
            part.delete()
        }
        EnginePlugin.emit(
            mapOf(
                "type" to "downloadDone", "tabId" to "",
                "id" to task.id, "path" to target.absolutePath,
                "filename" to target.name
            )
        )
    }

    /** Shared copy loop; returns false if cancelled. */
    private fun copyLoop(task: Task, input: InputStream, out: FileOutputStream): Boolean {
        val buffer = ByteArray(64 * 1024)
        var lastEmit = System.currentTimeMillis()
        var lastBytes = task.downloaded
        while (true) {
            if (task.cancelled) return false
            while (task.paused && !task.cancelled) {
                emitProgress(task, 0)
                Thread.sleep(400)
            }
            if (task.cancelled) return false
            val read = input.read(buffer)
            if (read < 0) break
            out.write(buffer, 0, read)
            task.downloaded += read
            val now = System.currentTimeMillis()
            if (now - lastEmit >= 300) {
                val speed = (task.downloaded - lastBytes) * 1000 / (now - lastEmit).coerceAtLeast(1)
                emitProgress(task, speed)
                lastEmit = now
                lastBytes = task.downloaded
            }
        }
        out.flush()
        emitProgress(task, 0)
        return true
    }

    private fun runStream(task: Task) {
        val dir = downloadsDir()
        val part = File(dir, task.filename + ".part")
        task.partFile = part
        task.downloaded = 0
        emitStarted(task)
        val input = task.stream ?: throw IllegalStateException("missing stream")
        FileOutputStream(part, false).use { out ->
            if (!copyLoop(task, input, out)) {
                part.delete()
                return
            }
        }
        try { input.close() } catch (e: Exception) { /* ignore */ }
        finish(task, part)
    }

    private fun runHttp(task: Task) {
        val dir = downloadsDir()
        val part = File(dir, task.filename + ".part")
        task.partFile = part
        var existing = if (part.exists()) part.length() else 0L
        task.downloaded = existing

        var url = task.url
        var redirects = 0
        while (true) {
            val target = URL(url)
            val proxyAddress = socksProxy
            val useProxy = proxyAddress != null &&
                target.host != "127.0.0.1" && target.host != "localhost"
            val conn = (if (useProxy) {
                target.openConnection(Proxy(Proxy.Type.SOCKS, proxyAddress))
            } else {
                target.openConnection()
            } as HttpURLConnection).apply {
                connectTimeout = 30_000
                readTimeout = 60_000
                instanceFollowRedirects = false
                setRequestProperty("Accept-Encoding", "identity")
                task.cookie?.takeIf { it.isNotBlank() }?.let { setRequestProperty("Cookie", it) }
                task.userAgent?.takeIf { it.isNotBlank() }?.let { setRequestProperty("User-Agent", it) }
                task.referer?.takeIf { it.isNotBlank() }?.let { setRequestProperty("Referer", it) }
                if (existing > 0) setRequestProperty("Range", "bytes=$existing-")
            }
            val code = conn.responseCode
            if (code in 301..308 && code != 304) {
                val location = conn.getHeaderField("Location")
                    ?: throw IllegalStateException("redirect without Location (HTTP $code)")
                conn.disconnect()
                if (++redirects > 10) throw IllegalStateException("too many redirects")
                url = URL(URL(url), location).toString()
                continue
            }
            if (code == 416 && existing > 0) {
                // Range not satisfiable: the .part file is already complete
                // (or stale). Treat as complete if a total is known.
                conn.disconnect()
                task.total = existing
                emitStarted(task)
                finish(task, part)
                return
            }
            if (code != 200 && code != 206) {
                conn.disconnect()
                throw IllegalStateException("HTTP $code for $url")
            }
            val append = code == 206 && existing > 0
            if (!append) {
                existing = 0
                task.downloaded = 0
            }
            val length = conn.contentLengthLong
            task.total = if (length >= 0) existing + length else -1
            // Server may suggest a better filename.
            filenameFromContentDisposition(conn.getHeaderField("Content-Disposition"))?.let {
                if (existing == 0L) task.filename = sanitizeFilename(it, url, conn.contentType)
            }
            emitStarted(task)
            conn.inputStream.use { input ->
                FileOutputStream(part, append).use { out ->
                    if (!copyLoop(task, input, out)) {
                        part.delete()
                        conn.disconnect()
                        return
                    }
                }
            }
            conn.disconnect()
            finish(task, part)
            return
        }
    }
}

/** Foreground service keeping downloads alive with a progress notification. */
class DownloadService : Service() {

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        ensureChannel(this)
        val notification = buildNotification(this)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_ID, notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
        instance = this
        if (DownloadManager.activeCount() == 0) {
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        if (instance === this) instance = null
        super.onDestroy()
    }

    companion object {
        private const val CHANNEL_ID = "netline_downloads"
        private const val NOTIFICATION_ID = 4101
        @Volatile private var instance: DownloadService? = null

        fun refresh() {
            val service = instance ?: return
            onMain {
                val manager = service.getSystemService(NotificationManager::class.java)
                manager?.notify(NOTIFICATION_ID, buildNotification(service))
            }
        }

        private fun ensureChannel(context: Context) {
            val manager = context.getSystemService(NotificationManager::class.java) ?: return
            if (manager.getNotificationChannel(CHANNEL_ID) == null) {
                manager.createNotificationChannel(
                    NotificationChannel(
                        CHANNEL_ID, "Downloads", NotificationManager.IMPORTANCE_LOW
                    )
                )
            }
        }

        private fun buildNotification(context: Context): Notification {
            val openIntent = context.packageManager.getLaunchIntentForPackage(context.packageName)
            val pending = if (openIntent != null) {
                PendingIntent.getActivity(
                    context, 0, openIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )
            } else null
            val percent = DownloadManager.progressPercent()
            val builder = Notification.Builder(context, CHANNEL_ID)
                .setSmallIcon(android.R.drawable.stat_sys_download)
                .setContentTitle("Netline")
                .setContentText(DownloadManager.summary())
                .setOngoing(true)
                .setOnlyAlertOnce(true)
            if (pending != null) builder.setContentIntent(pending)
            if (percent >= 0) builder.setProgress(100, percent, false)
            else builder.setProgress(0, 0, true)
            return builder.build()
        }
    }
}
