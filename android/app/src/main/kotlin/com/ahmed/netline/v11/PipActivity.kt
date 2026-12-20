package com.ahmed.netline.v11

import android.app.Activity
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.widget.FrameLayout
import com.ahmed.netline.engine.EnginePlugin
import com.ahmed.netline.engine.MediaController
import org.mozilla.geckoview.GeckoSession
import org.mozilla.geckoview.GeckoView

/**
 * Dedicated PiP host. For web video it hosts the cloned GeckoSession that
 * GeckoView's experimental PiP controller creates from a placement token.
 * For Netline's offline playlist it hosts the MediaPlayer surface instead.
 * Keeping this out of MainActivity means the Flutter UI is not shrunk into
 * the PiP window.
 */
class PipActivity : Activity() {
    companion object {
        @Volatile var pendingWebSession: GeckoSession? = null
        @Volatile var pendingSourceTabId: String = ""
        @Volatile var pendingPlaylist: Boolean = false
        @Volatile private var instance: PipActivity? = null

        fun closeCurrent() {
            instance?.runOnUiThread { instance?.finish() }
        }
    }

    private var webSession: GeckoSession? = null
    private var sourceTabId: String = ""
    private var playlist: Boolean = false
    private var geckoView: GeckoView? = null
    private var enteredPip = false
    private var receiverRegistered = false

    private val actionReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            when (intent?.action) {
                PipHelper.ACTION_PLAY -> {
                    if (playlist) MediaController.resume()
                    else EnginePlugin.setWebMediaPlaying(sourceTabId, true)
                    refreshActions(true)
                }
                PipHelper.ACTION_PAUSE -> {
                    if (playlist) MediaController.pause()
                    else EnginePlugin.setWebMediaPlaying(sourceTabId, false)
                    refreshActions(false)
                }
                PipHelper.ACTION_CLOSE -> {
                    if (playlist) MediaController.stop(this@PipActivity)
                    finish()
                }
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        instance = this
        webSession = pendingWebSession
        sourceTabId = pendingSourceTabId
        playlist = pendingPlaylist
        pendingWebSession = null
        pendingSourceTabId = ""
        pendingPlaylist = false

        val root = FrameLayout(this).apply { setBackgroundColor(Color.BLACK) }
        if (playlist) {
            val surface = SurfaceView(this)
            surface.holder.addCallback(object : SurfaceHolder.Callback {
                override fun surfaceCreated(holder: SurfaceHolder) {
                    MediaController.attachExternalSurface(holder.surface)
                }

                override fun surfaceChanged(
                    holder: SurfaceHolder,
                    format: Int,
                    width: Int,
                    height: Int
                ) = Unit

                override fun surfaceDestroyed(holder: SurfaceHolder) {
                    MediaController.detachExternalSurface(holder.surface)
                }
            })
            root.addView(
                surface,
                FrameLayout.LayoutParams(
                    FrameLayout.LayoutParams.MATCH_PARENT,
                    FrameLayout.LayoutParams.MATCH_PARENT
                )
            )
        } else {
            val session = webSession
            if (session == null) {
                finish()
                return
            }
            geckoView = GeckoView(this).also {
                it.setSession(session)
                root.addView(
                    it,
                    FrameLayout.LayoutParams(
                        FrameLayout.LayoutParams.MATCH_PARENT,
                        FrameLayout.LayoutParams.MATCH_PARENT
                    )
                )
            }
        }
        setContentView(root)
        registerActions()
        // Enter on the next frame, after the surface/session is attached.
        root.post {
            val state = if (playlist) MediaController.state() else emptyMap()
            val playing = if (playlist) state["playing"] == true else true
            enteredPip = PipHelper.enter(this, 16, 9, playing)
            if (!enteredPip) {
                // Unsupported/refused: do not leave a black activity behind.
                finish()
            }
        }
    }

    private fun registerActions() {
        val filter = IntentFilter().apply {
            addAction(PipHelper.ACTION_PLAY)
            addAction(PipHelper.ACTION_PAUSE)
            addAction(PipHelper.ACTION_CLOSE)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(actionReceiver, filter, RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            registerReceiver(actionReceiver, filter)
        }
        receiverRegistered = true
    }

    private fun refreshActions(playing: Boolean) {
        PipHelper.updateActions(this, 16, 9, playing)
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode)
        EnginePlugin.emitPipState(sourceTabId, isInPictureInPictureMode, playlist)
        if (!isInPictureInPictureMode && enteredPip && !isFinishing) {
            // User expanded PiP back to full screen or dismissed it. For web
            // video, closing this host returns control to the original tab.
            finish()
        }
    }

    override fun onStop() {
        super.onStop()
        if (enteredPip && !isInPictureInPictureMode && !isChangingConfigurations) {
            finish()
        }
    }

    override fun onDestroy() {
        if (receiverRegistered) {
            try { unregisterReceiver(actionReceiver) } catch (e: Exception) { /* ignore */ }
            receiverRegistered = false
        }
        try { geckoView?.releaseSession() } catch (e: Exception) { /* ignore */ }
        webSession?.let { session ->
            try { session.close() } catch (e: Exception) { /* ignore */ }
        }
        if (instance === this) instance = null
        EnginePlugin.onPipActivityDestroyed(sourceTabId, playlist)
        super.onDestroy()
    }
}
