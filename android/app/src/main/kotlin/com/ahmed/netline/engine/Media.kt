package com.ahmed.netline.engine

import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.Color
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.net.Uri
import android.os.Build
import android.os.IBinder
import android.view.Gravity
import android.view.Surface
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.TextView
import java.io.File

/**
 * Offline media playback (playlist feature).
 *
 * Audio (and video audio track) runs in [MediaPlaybackService], a foreground
 * service of type mediaPlayback declared in the manifest, with play/pause and
 * stop actions in its notification.
 *
 * Video picture: a full-screen [SurfaceView] overlay while Netline is in
 * the foreground, transferred to PipActivity's surface for picture-in-
 * picture. Playback itself lives in the foreground service, so leaving the
 * app keeps video (in PiP) or audio playing with notification/lock-screen
 * controls via a platform MediaSession.
 */
internal object MediaController {
    @Volatile var player: MediaPlayer? = null
    @Volatile var title: String = ""
    @Volatile var path: String = ""
    @Volatile var isVideo: Boolean = false
    @Volatile var prepared: Boolean = false
    private var overlay: FrameLayout? = null
    private var surfaceView: SurfaceView? = null
    @Volatile private var externalSurface: Surface? = null
    @Volatile var mediaSession: MediaSession? = null
        private set

    fun play(context: Context, path: String, title: String, isVideo: Boolean) {
        stopInternal(removeOverlay = true)
        this.path = path
        this.title = title.ifBlank { File(path).name }
        this.isVideo = isVideo
        this.prepared = false
        val mp = MediaPlayer()
        player = mp
        ensureMediaSession(context)
        mp.setAudioAttributes(
            AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(
                    if (isVideo) AudioAttributes.CONTENT_TYPE_MOVIE
                    else AudioAttributes.CONTENT_TYPE_MUSIC
                )
                .build()
        )
        if (path.startsWith("http://") || path.startsWith("https://") ||
            path.startsWith("content://")
        ) {
            mp.setDataSource(context, Uri.parse(path))
        } else {
            mp.setDataSource(path)
        }
        mp.setOnPreparedListener {
            prepared = true
            if (isVideo && externalSurface == null) attachOverlayIfPossible()
            externalSurface?.let { surface ->
                try { it.setSurface(surface) } catch (e: Exception) { /* ignore */ }
            }
            it.start()
            updateMediaSession()
            MediaPlaybackService.refresh()
            emitState()
        }
        mp.setOnCompletionListener {
            emitState()
            stop(context)
        }
        mp.setOnErrorListener { _, what, extra ->
            EnginePlugin.emit(
                mapOf(
                    "type" to "loadError", "tabId" to "", "url" to path,
                    "message" to "media error what=$what extra=$extra"
                )
            )
            stop(context)
            true
        }
        mp.prepareAsync()
        // Start the foreground service so playback survives backgrounding.
        val intent = Intent(context, MediaPlaybackService::class.java)
            .setAction(MediaPlaybackService.ACTION_START)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        } catch (e: Exception) {
            // Refused from background: playback still works in-process.
        }
    }

    fun pause() {
        val mp = player ?: return
        if (prepared && mp.isPlaying) mp.pause()
        updateMediaSession()
        MediaPlaybackService.refresh()
        emitState()
    }

    fun resume() {
        val mp = player ?: return
        if (prepared && !mp.isPlaying) mp.start()
        updateMediaSession()
        MediaPlaybackService.refresh()
        emitState()
    }

    fun toggle() {
        val mp = player ?: return
        if (prepared && mp.isPlaying) pause() else resume()
    }

    fun stop(context: Context) {
        stopInternal(removeOverlay = true)
        try {
            context.stopService(Intent(context, MediaPlaybackService::class.java))
        } catch (e: Exception) { /* ignore */ }
        emitState()
    }

    private fun stopInternal(removeOverlay: Boolean) {
        val mp = player
        player = null
        prepared = false
        externalSurface = null
        updateMediaSession(stopped = true)
        if (mp != null) {
            try { if (mp.isPlaying) mp.stop() } catch (e: Exception) { /* ignore */ }
            try { mp.release() } catch (e: Exception) { /* ignore */ }
        }
        if (removeOverlay) onMain { detachOverlay() }
    }

    fun state(): Map<String, Any?> {
        val mp = player
        var playing = false
        var position = 0
        var duration = 0
        var width = 0
        var height = 0
        if (mp != null && prepared) {
            try {
                playing = mp.isPlaying
                position = mp.currentPosition
                duration = mp.duration.coerceAtLeast(0)
                width = mp.videoWidth
                height = mp.videoHeight
            } catch (e: Exception) { /* player released */ }
        }
        return mapOf(
            "playing" to playing,
            "position" to position,
            "duration" to duration,
            "title" to title,
            "path" to path,
            "isVideo" to isVideo,
            "videoWidth" to width,
            "videoHeight" to height,
            "hasPlayer" to (mp != null)
        )
    }

    private fun emitState() {
        val s = state()
        EnginePlugin.emit(
            mapOf(
                "type" to "mediaState", "tabId" to "",
                "playing" to s["playing"], "position" to s["position"],
                "duration" to s["duration"], "title" to s["title"]
            )
        )
    }

    /** Transfer the video picture to PipActivity (or back by detaching). */
    fun attachExternalSurface(surface: Surface) {
        externalSurface = surface
        onMain { detachOverlay() }
        try { player?.setSurface(surface) } catch (e: Exception) { /* ignore */ }
    }

    fun detachExternalSurface(surface: Surface) {
        if (externalSurface === surface) externalSurface = null
        try { player?.setSurface(null) } catch (e: Exception) { /* ignore */ }
        if (isVideo && player != null) attachOverlayIfPossible()
    }

    private fun ensureMediaSession(context: Context) {
        if (mediaSession != null) return
        val session = MediaSession(context, "NetlineMedia")
        session.setCallback(object : MediaSession.Callback() {
            override fun onPlay() = resume()
            override fun onPause() = pause()
            override fun onStop() = stop(context)
            override fun onSeekTo(pos: Long) {
                try { player?.seekTo(pos.toInt()) } catch (e: Exception) { /* ignore */ }
                updateMediaSession()
            }
        })
        session.isActive = true
        mediaSession = session
    }

    private fun updateMediaSession(stopped: Boolean = false) {
        val session = mediaSession ?: return
        val mp = player
        val playing = !stopped && mp != null && prepared && try {
            mp.isPlaying
        } catch (e: Exception) {
            false
        }
        val position = if (mp != null && prepared) {
            try { mp.currentPosition.toLong() } catch (e: Exception) { 0L }
        } else 0L
        val state = when {
            stopped || mp == null -> PlaybackState.STATE_STOPPED
            playing -> PlaybackState.STATE_PLAYING
            prepared -> PlaybackState.STATE_PAUSED
            else -> PlaybackState.STATE_BUFFERING
        }
        session.setPlaybackState(
            PlaybackState.Builder()
                .setState(state, position, if (playing) 1f else 0f)
                .setActions(
                    PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or
                        PlaybackState.ACTION_PLAY_PAUSE or PlaybackState.ACTION_STOP or
                        PlaybackState.ACTION_SEEK_TO
                )
                .build()
        )
        session.setMetadata(
            android.media.MediaMetadata.Builder()
                .putString(android.media.MediaMetadata.METADATA_KEY_TITLE, title)
                .putLong(
                    android.media.MediaMetadata.METADATA_KEY_DURATION,
                    (state()["duration"] as? Number)?.toLong() ?: 0L
                )
                .build()
        )
    }

    // ---- video overlay on the activity decor view ----

    private fun attachOverlayIfPossible() {
        onMain {
            val activity: Activity = EnginePlugin.currentActivity() ?: return@onMain
            detachOverlay()
            val decor = activity.window?.decorView as? ViewGroup ?: return@onMain
            val container = FrameLayout(activity).apply {
                setBackgroundColor(Color.BLACK)
                layoutParams = FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.MATCH_PARENT
                )
            }
            val surface = SurfaceView(activity).apply {
                layoutParams = FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    Gravity.CENTER
                )
            }
            surface.holder.addCallback(object : SurfaceHolder.Callback {
                override fun surfaceCreated(holder: SurfaceHolder) {
                    try { player?.setSurface(holder.surface) } catch (e: Exception) { /* ignore */ }
                }

                override fun surfaceChanged(
                    holder: SurfaceHolder, format: Int, width: Int, height: Int
                ) { /* MediaPlayer scales to the surface */ }

                override fun surfaceDestroyed(holder: SurfaceHolder) {
                    try { player?.setSurface(null) } catch (e: Exception) { /* ignore */ }
                }
            })
            surface.setOnClickListener { toggle() }
            val close = TextView(activity).apply {
                text = "✕"
                textSize = 22f
                setTextColor(Color.WHITE)
                setPadding(36, 24, 36, 24)
                layoutParams = FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                    Gravity.TOP or Gravity.END
                )
                setOnClickListener { stop(activity) }
            }
            container.addView(surface)
            container.addView(close)
            decor.addView(container)
            overlay = container
            surfaceView = surface
        }
    }

    private fun detachOverlay() {
        val container = overlay ?: return
        overlay = null
        surfaceView = null
        (container.parent as? ViewGroup)?.removeView(container)
    }
}

/** Foreground service (mediaPlayback) with playback controls in the notification. */
class MediaPlaybackService : Service() {

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        ensureChannel(this)
        when (intent?.action) {
            ACTION_TOGGLE -> MediaController.toggle()
            ACTION_STOP -> {
                MediaController.stop(this)
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
                return START_NOT_STICKY
            }
        }
        val notification = buildNotification(this)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_ID, notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
        instance = this
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        if (instance === this) instance = null
        super.onDestroy()
    }

    companion object {
        const val ACTION_START = "com.ahmed.netline.media.START"
        const val ACTION_TOGGLE = "com.ahmed.netline.media.TOGGLE"
        const val ACTION_STOP = "com.ahmed.netline.media.STOP"
        private const val CHANNEL_ID = "netline_media"
        private const val NOTIFICATION_ID = 4102
        @Volatile private var instance: MediaPlaybackService? = null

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
                        CHANNEL_ID, "Media playback", NotificationManager.IMPORTANCE_LOW
                    )
                )
            }
        }

        private fun servicePendingIntent(context: Context, action: String, code: Int): PendingIntent {
            val intent = Intent(context, MediaPlaybackService::class.java).setAction(action)
            return PendingIntent.getService(
                context, code, intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
        }

        private fun buildNotification(context: Context): Notification {
            val state = MediaController.state()
            val playing = state["playing"] as? Boolean ?: false
            val openIntent = context.packageManager.getLaunchIntentForPackage(context.packageName)
            val builder = Notification.Builder(context, CHANNEL_ID)
            MediaController.mediaSession?.sessionToken?.let { token ->
                builder.setStyle(
                    Notification.MediaStyle()
                        .setMediaSession(token)
                        .setShowActionsInCompactView(0, 1)
                )
            }
            builder
                .setSmallIcon(
                    if (playing) android.R.drawable.ic_media_pause
                    else android.R.drawable.ic_media_play
                )
                .setContentTitle(MediaController.title.ifBlank { "Netline" })
                .setContentText(if (playing) "Playing" else "Paused")
                .setOngoing(playing)
                .setOnlyAlertOnce(true)
                .addAction(
                    Notification.Action.Builder(
                        if (playing) android.R.drawable.ic_media_pause
                        else android.R.drawable.ic_media_play,
                        if (playing) "Pause" else "Play",
                        servicePendingIntent(context, ACTION_TOGGLE, 1)
                    ).build()
                )
                .addAction(
                    Notification.Action.Builder(
                        android.R.drawable.ic_menu_close_clear_cancel,
                        "Stop",
                        servicePendingIntent(context, ACTION_STOP, 2)
                    ).build()
                )
            if (openIntent != null) {
                builder.setContentIntent(
                    PendingIntent.getActivity(
                        context, 0, openIntent,
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                    )
                )
            }
            return builder.build()
        }
    }
}
