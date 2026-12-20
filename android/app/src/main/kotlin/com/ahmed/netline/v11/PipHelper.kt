package com.ahmed.netline.v11

import android.app.Activity
import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Rect
import android.graphics.drawable.Icon
import android.os.Build
import android.util.Rational

/**
 * Picture-in-picture for video playback (API 26+, which is Netline's minSdk).
 *
 * Integration (coordinator):
 *  - Manifest: MainActivity needs `android:supportsPictureInPicture="true"`
 *    and `screenLayout` added to its existing `android:configChanges`
 *    (screenSize|smallestScreenSize are already there).
 *  - Register a BroadcastReceiver (or handle in onNewIntent) for
 *    [ACTION_PLAY], [ACTION_PAUSE] and [ACTION_CLOSE]; they are sent to
 *    Netline's own package only.
 *  - Override Activity.onPictureInPictureModeChanged to hide/show chrome,
 *    and call [updateActions] whenever play state changes while in PiP.
 */
object PipHelper {

    /** Broadcast action sent when the PiP "play" button is tapped. */
    const val ACTION_PLAY = "com.ahmed.netline.v11.PIP_PLAY"

    /** Broadcast action sent when the PiP "pause" button is tapped. */
    const val ACTION_PAUSE = "com.ahmed.netline.v11.PIP_PAUSE"

    /** Broadcast action sent when the PiP "close" button is tapped. */
    const val ACTION_CLOSE = "com.ahmed.netline.v11.PIP_CLOSE"

    // Android rejects aspect ratios outside [1/2.39, 2.39].
    private const val MAX_RATIO = 2.39f

    /** True when this device/launcher supports PiP at all. */
    fun isSupported(context: Context): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            context.packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)

    /** True when [activity] is currently showing in the PiP window. */
    fun isInPip(activity: Activity): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && activity.isInPictureInPictureMode

    /**
     * Enter PiP for a video of [videoWidth]x[videoHeight] pixels.
     * [playing] picks the play/pause action icon; [sourceRect] is the video
     * view's on-screen rect for the enter animation (optional).
     * Returns false when PiP is unsupported or the system refused.
     */
    fun enter(
        activity: Activity,
        videoWidth: Int,
        videoHeight: Int,
        playing: Boolean,
        sourceRect: Rect? = null
    ): Boolean {
        if (!isSupported(activity)) return false
        val params = buildParams(activity, videoWidth, videoHeight, playing, sourceRect)
        return try {
            activity.enterPictureInPictureMode(params)
        } catch (e: IllegalStateException) {
            false // e.g. activity finishing / not resumed
        }
    }

    /** Refresh the PiP buttons after play state changes while already in PiP. */
    fun updateActions(activity: Activity, videoWidth: Int, videoHeight: Int, playing: Boolean) {
        if (!isInPip(activity)) return
        activity.setPictureInPictureParams(
            buildParams(activity, videoWidth, videoHeight, playing, null)
        )
    }

    /** Build the params (aspect ratio clamped to the range Android accepts). */
    fun buildParams(
        context: Context,
        videoWidth: Int,
        videoHeight: Int,
        playing: Boolean,
        sourceRect: Rect? = null
    ): PictureInPictureParams {
        val builder = PictureInPictureParams.Builder()
            .setAspectRatio(clampedRatio(videoWidth, videoHeight))
            .setActions(listOf(playPauseAction(context, playing), closeAction(context)))
        if (sourceRect != null && !sourceRect.isEmpty) {
            builder.setSourceRectHint(sourceRect)
        }
        // Seamless resize looks right for video; API 31+ only.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setSeamlessResizeEnabled(true)
        }
        return builder.build()
    }

    /** Video aspect ratio clamped into Android's accepted PiP range. */
    fun clampedRatio(videoWidth: Int, videoHeight: Int): Rational {
        if (videoWidth <= 0 || videoHeight <= 0) return Rational(16, 9)
        val ratio = videoWidth.toFloat() / videoHeight.toFloat()
        return when {
            ratio > MAX_RATIO -> Rational(239, 100)
            ratio < 1f / MAX_RATIO -> Rational(100, 239)
            else -> Rational(videoWidth, videoHeight)
        }
    }

    /** Play or pause RemoteAction, depending on current state. */
    private fun playPauseAction(context: Context, playing: Boolean): RemoteAction {
        val iconRes = if (playing) android.R.drawable.ic_media_pause
        else android.R.drawable.ic_media_play
        val title = if (playing) "Pause" else "Play"
        val action = if (playing) ACTION_PAUSE else ACTION_PLAY
        return RemoteAction(
            Icon.createWithResource(context, iconRes),
            title,
            title,
            broadcastIntent(context, action, if (playing) 1 else 2)
        )
    }

    /** Close RemoteAction (stops playback / leaves PiP; receiver decides). */
    private fun closeAction(context: Context): RemoteAction = RemoteAction(
        Icon.createWithResource(context, android.R.drawable.ic_menu_close_clear_cancel),
        "Close",
        "Close",
        broadcastIntent(context, ACTION_CLOSE, 3)
    )

    /** Immutable PendingIntent broadcasting [action] to Netline itself. */
    private fun broadcastIntent(context: Context, action: String, requestCode: Int): PendingIntent {
        val intent = Intent(action).setPackage(context.packageName)
        return PendingIntent.getBroadcast(
            context,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }
}
