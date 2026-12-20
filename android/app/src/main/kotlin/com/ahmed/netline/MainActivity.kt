package com.ahmed.netline

import android.content.Intent
import android.content.res.Configuration
import com.ahmed.netline.delta.DeltaUpdatePlugin
import com.ahmed.netline.engine.EnginePlugin
import com.ahmed.netline.vpn.VpnPlugin
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        EnginePlugin.register(flutterEngine, this)
        DeltaUpdatePlugin.register(flutterEngine, this)
        VpnPlugin.register(flutterEngine, this)
        EnginePlugin.handleIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        EnginePlugin.handleIntent(intent)
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        EnginePlugin.onUserLeaveHint(this)
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        EnginePlugin.onPictureInPictureModeChanged(isInPictureInPictureMode)
    }
}
