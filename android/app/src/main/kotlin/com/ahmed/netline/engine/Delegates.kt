package com.ahmed.netline.engine

import android.Manifest
import android.app.AlertDialog
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.text.InputType
import android.widget.EditText
import android.widget.LinearLayout
import androidx.core.content.ContextCompat
import org.mozilla.geckoview.AllowOrDeny
import org.mozilla.geckoview.Autocomplete
import org.mozilla.geckoview.ContentBlocking
import org.mozilla.geckoview.GeckoResult
import org.mozilla.geckoview.GeckoSession
import com.ahmed.netline.v11.SitePermissions
import org.mozilla.geckoview.MediaSession
import org.mozilla.geckoview.PictureInPictureController
import org.mozilla.geckoview.TranslationsController
import org.mozilla.geckoview.SlowScriptResponse
import org.mozilla.geckoview.WebRequestError
import org.mozilla.geckoview.WebResponse
import org.json.JSONObject
import java.util.UUID

/**
 * All GeckoSession delegates for one tab. Translates engine callbacks into
 * the SPEC event contract via [EnginePlugin.emit].
 */
internal class TabDelegates(private val tab: TabState) :
    GeckoSession.NavigationDelegate,
    GeckoSession.ProgressDelegate,
    GeckoSession.ContentDelegate,
    GeckoSession.HistoryDelegate,
    GeckoSession.PermissionDelegate,
    GeckoSession.PromptDelegate,
    GeckoSession.MediaDelegate,
    MediaSession.Delegate,
    ContentBlocking.Delegate,
    PictureInPictureController.SessionPictureInPicture.Delegate,
    TranslationsController.SessionTranslation.Delegate {

    private fun emit(type: String, extra: Map<String, Any?> = emptyMap()) {
        EnginePlugin.emit(mapOf("type" to type, "tabId" to tab.id) + extra)
    }

    fun attach(session: GeckoSession) {
        session.setNavigationDelegate(this)
        session.setProgressDelegate(this)
        session.setContentDelegate(this)
        session.setHistoryDelegate(this)
        session.setPermissionDelegate(this)
        session.setPromptDelegate(this)
        session.setMediaDelegate(this)
        session.setMediaSessionDelegate(this)
        session.setContentBlockingDelegate(this)
        session.setPictureInPictureDelegate(this)
        session.setTranslationsSessionDelegate(this)
    }

    // ---------- NavigationDelegate ----------

    override fun onLocationChange(
        session: GeckoSession,
        url: String?,
        perms: MutableList<GeckoSession.PermissionDelegate.ContentPermission>,
        hasUserGesture: Boolean
    ) {
        if (!url.isNullOrBlank()) {
            tab.url = url
            emit("urlChanged", mapOf("url" to url))
        }
    }

    override fun onCanGoBack(session: GeckoSession, canGoBack: Boolean) {
        tab.canGoBack = canGoBack
        emit("canGoBack", mapOf("value" to canGoBack))
    }

    override fun onCanGoForward(session: GeckoSession, canGoForward: Boolean) {
        tab.canGoForward = canGoForward
        emit("canGoForward", mapOf("value" to canGoForward))
    }

    override fun onLoadRequest(
        session: GeckoSession,
        request: GeckoSession.NavigationDelegate.LoadRequest
    ): GeckoResult<AllowOrDeny> {
        val uri = request.uri ?: return GeckoResult.allow()
        val scheme = Uri.parse(uri).scheme?.lowercase() ?: ""
        val webSchemes = setOf("http", "https", "about", "data", "blob", "file", "moz-extension", "view-source")
        if (scheme !in webSchemes) {
            // tel:, mailto:, intent:, market:, whatsapp: ... hand to the OS.
            EnginePlugin.openExternal(uri)
            emit("externalUrl", mapOf("url" to uri))
            return GeckoResult.deny()
        }
        if (request.target == GeckoSession.NavigationDelegate.TARGET_WINDOW_NEW) {
            emit("newTabRequest", mapOf("url" to uri))
            return GeckoResult.deny()
        }
        return GeckoResult.allow()
    }

    override fun onNewSession(session: GeckoSession, uri: String): GeckoResult<GeckoSession> {
        // window.open / target=_blank that GeckoView routes here: create the
        // session now (GeckoView needs it), register it under a generated id
        // and tell Dart. Dart adopting that id in createTab reuses this
        // session instead of making a second one.
        val newTab = EnginePlugin.createTabInternal(
            id = "tab-" + UUID.randomUUID().toString(),
            private = tab.private,
            container = tab.container
        )
        EnginePlugin.emit(
            mapOf(
                "type" to "newTabRequest", "tabId" to newTab.id,
                "url" to uri, "fromTabId" to tab.id
            )
        )
        return GeckoResult.fromValue(newTab.session)
    }

    override fun onLoadError(
        session: GeckoSession,
        uri: String?,
        error: WebRequestError
    ): GeckoResult<String>? {
        emit(
            "loadError",
            mapOf(
                "url" to (uri ?: tab.url),
                "message" to "error ${error.code} (category ${error.category})",
                "code" to error.code,
                "category" to error.category
            )
        )
        return null // null = GeckoView shows its built-in error page
    }

    // ---------- ProgressDelegate ----------

    override fun onPageStart(session: GeckoSession, url: String) {
        tab.url = url
        tab.loading = true
        tab.blockedCount = 0
        emit("pageStart", mapOf("url" to url))
    }

    override fun onPageStop(session: GeckoSession, success: Boolean) {
        tab.loading = false
        emit(
            "pageFinish",
            mapOf("url" to tab.url, "title" to tab.title, "success" to success)
        )
        emit("progress", mapOf("value" to 100))
    }

    override fun onProgressChange(session: GeckoSession, progress: Int) {
        emit("progress", mapOf("value" to progress.coerceIn(0, 100)))
    }

    override fun onSessionStateChange(
        session: GeckoSession,
        sessionState: GeckoSession.SessionState
    ) {
        if (tab.private) return
        val now = System.currentTimeMillis()
        if (now - tab.lastSessionStateEmitMs < 2000) return
        tab.lastSessionStateEmitMs = now
        val encoded = sessionState.toString() ?: return
        if (encoded.length > 512 * 1024) return
        tab.sessionState = encoded
        emit("sessionState", mapOf("state" to encoded))
    }

    override fun onSecurityChange(
        session: GeckoSession,
        securityInfo: GeckoSession.ProgressDelegate.SecurityInformation
    ) {
        emit(
            "securityChange",
            mapOf(
                "isSecure" to securityInfo.isSecure,
                "host" to securityInfo.host,
                "origin" to securityInfo.origin
            )
        )
    }

    // ---------- ContentDelegate ----------

    override fun onTitleChange(session: GeckoSession, title: String?) {
        tab.title = title ?: ""
        emit("titleChanged", mapOf("title" to tab.title, "url" to tab.url))
    }

    override fun onFullScreen(session: GeckoSession, fullScreen: Boolean) {
        emit("fullscreen", mapOf("on" to fullScreen))
    }

    override fun onWebAppManifest(session: GeckoSession, manifest: JSONObject) {
        tab.webAppManifest = manifest.toString()
        emit("webAppManifest", mapOf("manifest" to tab.webAppManifest))
    }

    override fun onCloseRequest(session: GeckoSession) {
        emit("tabCloseRequest")
    }

    override fun onCrash(session: GeckoSession) {
        emit("loadError", mapOf("url" to tab.url, "message" to "content process crashed"))
    }

    override fun onKill(session: GeckoSession) {
        emit("loadError", mapOf("url" to tab.url, "message" to "content process killed"))
    }

    override fun onContextMenu(
        session: GeckoSession,
        screenX: Int,
        screenY: Int,
        element: GeckoSession.ContentDelegate.ContextElement
    ) {
        emit(
            "contextMenu",
            mapOf(
                "x" to screenX, "y" to screenY,
                "linkUri" to element.linkUri, "srcUri" to element.srcUri,
                "title" to element.title, "altText" to element.altText,
                "linkText" to element.linkText, "elementType" to element.type,
                "baseUri" to element.baseUri
            )
        )
    }

    override fun onExternalResponse(session: GeckoSession, response: WebResponse) {
        // A response GeckoView cannot render: this is the download path.
        val url = response.uri ?: return
        val disposition = response.headers["Content-Disposition"]
            ?: response.headers["content-disposition"]
        val contentType = response.headers["Content-Type"]
            ?: response.headers["content-type"]
        val length = (response.headers["Content-Length"]
            ?: response.headers["content-length"])?.toLongOrNull() ?: -1L
        val filename = DownloadManager.sanitizeFilename(
            DownloadManager.filenameFromContentDisposition(disposition), url, contentType
        )
        val id = "dl-" + UUID.randomUUID().toString()
        val body = response.body
        if (body != null) {
            // Stream straight from the authenticated session response.
            DownloadManager.startStream(id, url, filename, length, body)
        } else {
            DownloadManager.startHttp(id, url, filename, null, null, tab.url)
        }
    }

    override fun onSlowScript(
        session: GeckoSession,
        scriptFileName: String
    ): GeckoResult<SlowScriptResponse>? = null // let it continue

    // ---------- HistoryDelegate ----------

    override fun onVisited(
        session: GeckoSession,
        url: String,
        lastVisitedURL: String?,
        flags: Int
    ): GeckoResult<Boolean> = GeckoResult.fromValue(true)

    override fun getVisited(
        session: GeckoSession,
        urls: Array<String>
    ): GeckoResult<BooleanArray> = GeckoResult.fromValue(BooleanArray(urls.size))

    override fun hasVisitedHostSince(
        session: GeckoSession,
        host: String,
        after: Long,
        before: Long
    ): GeckoResult<Boolean> = GeckoResult.fromValue(false)

    // ---------- ContentBlocking.Delegate ----------

    override fun onContentBlocked(session: GeckoSession, event: ContentBlocking.BlockEvent) {
        if (!event.isBlocking) return
        tab.blockedCount++
        val category = when {
            event.getAntiTrackingCategory() != 0 -> "tracking"
            event.getSafeBrowsingCategory() != 0 -> "safebrowsing"
            event.getCookieBehaviorCategory() != 0 -> "cookie"
            else -> "etp"
        }
        EnginePlugin.emitBlocked(tab, hostOf(event.uri).ifBlank { hostOf(tab.url) }, category)
    }

    // ---------- MediaDelegate / MediaSession.Delegate ----------

    override fun onRecordingStatusChanged(
        session: GeckoSession,
        devices: Array<GeckoSession.MediaDelegate.RecordingDevice>
    ) {
        emit(
            "recordingStatus",
            mapOf("recording" to devices.any { it.status == GeckoSession.MediaDelegate.RecordingDevice.Status.RECORDING })
        )
    }

    override fun onMetadata(
        session: GeckoSession,
        mediaSession: MediaSession,
        metadata: MediaSession.Metadata
    ) {
        tab.mediaTitle = metadata.title ?: ""
        emit(
            "mediaSession",
            mapOf(
                "title" to metadata.title, "artist" to metadata.artist,
                "album" to metadata.album, "playing" to true
            )
        )
    }

    override fun onPlay(session: GeckoSession, mediaSession: MediaSession) {
        tab.mediaPlaying = true
        emit("mediaSession", mapOf("playing" to true, "title" to tab.mediaTitle))
    }

    override fun onPause(session: GeckoSession, mediaSession: MediaSession) {
        tab.mediaPlaying = false
        emit("mediaSession", mapOf("playing" to false, "title" to tab.mediaTitle))
    }

    override fun onDeactivated(session: GeckoSession, mediaSession: MediaSession) {
        tab.mediaPlaying = false
        emit("mediaSession", mapOf("playing" to false, "deactivated" to true))
    }

    // ---------- Picture-in-picture / translations ----------

    override fun onEnterPictureInPicture(session: GeckoSession, placementToken: String) {
        EnginePlugin.onEnterPictureInPicture(tab, placementToken)
    }

    override fun onExitPictureInPicture(session: GeckoSession) {
        EnginePlugin.onExitPictureInPicture(tab)
    }

    override fun onOfferTranslate(session: GeckoSession) {
        emit("translationOffer")
    }

    override fun onExpectedTranslate(session: GeckoSession) {
        emit("translationExpected")
    }

    override fun onTranslationStateChange(
        session: GeckoSession,
        translationState: TranslationsController.SessionTranslation.TranslationState?
    ) {
        val detected = translationState?.detectedLanguages
        tab.translationFrom = detected?.docLangTag ?: tab.translationFrom
        tab.translationError = translationState?.error ?: ""
        emit(
            "translationState",
            mapOf(
                "fromLanguage" to detected?.docLangTag,
                "userLanguage" to detected?.userLangTag,
                "supported" to (detected?.isDocLangTagSupported ?: false),
                "error" to translationState?.error,
                "engineReady" to (translationState?.isEngineReady ?: false),
                "hasVisibleChange" to (translationState?.hasVisibleChange ?: false),
                "requestedFrom" to translationState?.requestedTranslationPair?.fromLanguage,
                "requestedTo" to translationState?.requestedTranslationPair?.toLanguage
            )
        )
    }

    override fun onFullscreen(
        session: GeckoSession,
        mediaSession: MediaSession,
        enabled: Boolean,
        elementMetadata: MediaSession.ElementMetadata?
    ) {
        emit("fullscreen", mapOf("on" to enabled))
    }

    // ---------- PermissionDelegate ----------

    override fun onAndroidPermissionsRequest(
        session: GeckoSession,
        permissions: Array<String>?,
        callback: GeckoSession.PermissionDelegate.Callback
    ) {
        val perms = permissions?.filter { it.isNotBlank() }?.toTypedArray()
        if (perms.isNullOrEmpty()) {
            callback.grant()
            return
        }
        EnginePlugin.requestAndroidPermissions(perms) { granted ->
            if (granted) callback.grant() else callback.reject()
        }
    }

    override fun onContentPermissionRequest(
        session: GeckoSession,
        perm: GeckoSession.PermissionDelegate.ContentPermission
    ): GeckoResult<Int> {
        val allow = GeckoSession.PermissionDelegate.ContentPermission.VALUE_ALLOW
        val deny = GeckoSession.PermissionDelegate.ContentPermission.VALUE_DENY
        val context = EnginePlugin.appContextInternal()
        val host = hostOf(perm.uri).ifBlank { hostOf(tab.url) }
        when (perm.permission) {
            GeckoSession.PermissionDelegate.PERMISSION_AUTOPLAY_INAUDIBLE,
            GeckoSession.PermissionDelegate.PERMISSION_AUTOPLAY_AUDIBLE -> {
                val allowed = context != null && host.isNotBlank() &&
                    SitePermissions.autoplayAllowed(context, host)
                return GeckoResult.fromValue(if (allowed) allow else deny)
            }
            GeckoSession.PermissionDelegate.PERMISSION_PERSISTENT_STORAGE,
            GeckoSession.PermissionDelegate.PERMISSION_MEDIA_KEY_SYSTEM_ACCESS ->
                return GeckoResult.fromValue(allow)
            GeckoSession.PermissionDelegate.PERMISSION_TRACKING ->
                return GeckoResult.fromValue(deny)
        }
        val permissionName = when (perm.permission) {
            GeckoSession.PermissionDelegate.PERMISSION_GEOLOCATION -> "geolocation"
            GeckoSession.PermissionDelegate.PERMISSION_DESKTOP_NOTIFICATION -> "notifications"
            GeckoSession.PermissionDelegate.PERMISSION_XR -> "xr"
            GeckoSession.PermissionDelegate.PERMISSION_STORAGE_ACCESS -> "storageAccess"
            GeckoSession.PermissionDelegate.PERMISSION_LOCAL_NETWORK_ACCESS,
            GeckoSession.PermissionDelegate.PERMISSION_LOCAL_DEVICE_ACCESS -> "localNetwork"
            else -> "content${perm.permission}"
        }
        if (context != null && host.isNotBlank()) {
            SitePermissions.decision(context, host, permissionName)?.let { saved ->
                return GeckoResult.fromValue(if (saved) allow else deny)
            }
        }
        val result = GeckoResult<Int>()
        val activity = EnginePlugin.currentActivity()
        if (activity == null) return GeckoResult.fromValue(deny)
        val what = when (permissionName) {
            "geolocation" -> "your location"
            "notifications" -> "notifications"
            "xr" -> "VR/AR devices"
            "storageAccess" -> "cross-site storage"
            "localNetwork" -> "your local network"
            else -> "a device feature"
        }
        onMain {
            AlertDialog.Builder(activity)
                .setTitle(host.ifBlank { perm.uri ?: "" })
                .setMessage("Allow this site to access $what?")
                .setPositiveButton("Allow always") { _, _ ->
                    if (context != null && host.isNotBlank()) {
                        SitePermissions.setDecision(context, host, permissionName, "allow")
                    }
                    result.complete(allow)
                }
                .setNegativeButton("Deny always") { _, _ ->
                    if (context != null && host.isNotBlank()) {
                        SitePermissions.setDecision(context, host, permissionName, "deny")
                    }
                    result.complete(deny)
                }
                .setNeutralButton("Ask later") { _, _ -> result.complete(deny) }
                .setOnCancelListener { result.complete(deny) }
                .show()
        }
        return result
    }

    override fun onMediaPermissionRequest(
        session: GeckoSession,
        uri: String,
        video: Array<GeckoSession.PermissionDelegate.MediaSource>?,
        audio: Array<GeckoSession.PermissionDelegate.MediaSource>?,
        callback: GeckoSession.PermissionDelegate.MediaCallback
    ) {
        val activity = EnginePlugin.currentActivity()
        if (activity == null) {
            callback.reject()
            return
        }
        val context = EnginePlugin.appContextInternal()
        val host = hostOf(uri).ifBlank { hostOf(tab.url) }
        val requestedKinds = listOfNotNull(
            if (!video.isNullOrEmpty()) "camera" else null,
            if (!audio.isNullOrEmpty()) "microphone" else null
        )
        if (context != null && host.isNotBlank()) {
            val decisions = requestedKinds.map {
                SitePermissions.decision(context, host, it)
            }
            if (decisions.any { it == false }) {
                callback.reject()
                return
            }
            if (decisions.isNotEmpty() && decisions.all { it == true }) {
                val androidPerms = listOfNotNull(
                    if (!video.isNullOrEmpty()) Manifest.permission.CAMERA else null,
                    if (!audio.isNullOrEmpty()) Manifest.permission.RECORD_AUDIO else null
                ).filter {
                    ContextCompat.checkSelfPermission(activity, it) !=
                        PackageManager.PERMISSION_GRANTED
                }
                if (androidPerms.isEmpty()) {
                    callback.grant(video?.firstOrNull(), audio?.firstOrNull())
                } else {
                    EnginePlugin.requestAndroidPermissions(androidPerms.toTypedArray()) { granted ->
                        if (granted) callback.grant(video?.firstOrNull(), audio?.firstOrNull())
                        else callback.reject()
                    }
                }
                return
            }
        }
        val needed = mutableListOf<String>()
        if (!video.isNullOrEmpty() &&
            ContextCompat.checkSelfPermission(activity, Manifest.permission.CAMERA) !=
            PackageManager.PERMISSION_GRANTED
        ) needed.add(Manifest.permission.CAMERA)
        if (!audio.isNullOrEmpty() &&
            ContextCompat.checkSelfPermission(activity, Manifest.permission.RECORD_AUDIO) !=
            PackageManager.PERMISSION_GRANTED
        ) needed.add(Manifest.permission.RECORD_AUDIO)

        val grant = {
            callback.grant(video?.firstOrNull(), audio?.firstOrNull())
        }
        val kinds = listOfNotNull(
            if (!video.isNullOrEmpty()) "camera" else null,
            if (!audio.isNullOrEmpty()) "microphone" else null
        ).joinToString(" and ")
        onMain {
            AlertDialog.Builder(activity)
                .setTitle(hostOf(uri).ifBlank { uri })
                .setMessage("Allow this site to use your $kinds?")
                .setPositiveButton("Allow always") { _, _ ->
                    if (context != null && host.isNotBlank()) {
                        requestedKinds.forEach {
                            SitePermissions.setDecision(context, host, it, "allow")
                        }
                    }
                    if (needed.isEmpty()) {
                        grant()
                    } else {
                        EnginePlugin.requestAndroidPermissions(needed.toTypedArray()) { granted ->
                            if (granted) grant() else callback.reject()
                        }
                    }
                }
                .setNegativeButton("Deny always") { _, _ ->
                    if (context != null && host.isNotBlank()) {
                        requestedKinds.forEach {
                            SitePermissions.setDecision(context, host, it, "deny")
                        }
                    }
                    callback.reject()
                }
                .setNeutralButton("Ask later") { _, _ -> callback.reject() }
                .setOnCancelListener { callback.reject() }
                .show()
        }
    }

    // ---------- PromptDelegate ----------

    private fun promptResult(
        build: (complete: (GeckoSession.PromptDelegate.PromptResponse) -> Unit) -> Unit
    ): GeckoResult<GeckoSession.PromptDelegate.PromptResponse> {
        val result = GeckoResult<GeckoSession.PromptDelegate.PromptResponse>()
        onMain { build { response -> result.complete(response) } }
        return result
    }

    override fun onAlertPrompt(
        session: GeckoSession,
        prompt: GeckoSession.PromptDelegate.AlertPrompt
    ): GeckoResult<GeckoSession.PromptDelegate.PromptResponse> = promptResult { complete ->
        val activity = EnginePlugin.currentActivity()
        if (activity == null) {
            complete(prompt.dismiss())
            return@promptResult
        }
        AlertDialog.Builder(activity)
            .setTitle(prompt.title)
            .setMessage(prompt.message)
            .setPositiveButton("OK") { _, _ -> complete(prompt.dismiss()) }
            .setOnCancelListener { complete(prompt.dismiss()) }
            .show()
    }

    override fun onButtonPrompt(
        session: GeckoSession,
        prompt: GeckoSession.PromptDelegate.ButtonPrompt
    ): GeckoResult<GeckoSession.PromptDelegate.PromptResponse> = promptResult { complete ->
        val activity = EnginePlugin.currentActivity()
        if (activity == null) {
            complete(prompt.dismiss())
            return@promptResult
        }
        AlertDialog.Builder(activity)
            .setTitle(prompt.title)
            .setMessage(prompt.message)
            .setPositiveButton("OK") { _, _ ->
                complete(prompt.confirm(GeckoSession.PromptDelegate.ButtonPrompt.Type.POSITIVE))
            }
            .setNegativeButton("Cancel") { _, _ ->
                complete(prompt.confirm(GeckoSession.PromptDelegate.ButtonPrompt.Type.NEGATIVE))
            }
            .setOnCancelListener { complete(prompt.dismiss()) }
            .show()
    }

    override fun onTextPrompt(
        session: GeckoSession,
        prompt: GeckoSession.PromptDelegate.TextPrompt
    ): GeckoResult<GeckoSession.PromptDelegate.PromptResponse> = promptResult { complete ->
        val activity = EnginePlugin.currentActivity()
        if (activity == null) {
            complete(prompt.dismiss())
            return@promptResult
        }
        val input = EditText(activity).apply {
            setText(prompt.defaultValue ?: "")
            setSelection(text.length)
        }
        AlertDialog.Builder(activity)
            .setTitle(prompt.title)
            .setMessage(prompt.message)
            .setView(input)
            .setPositiveButton("OK") { _, _ -> complete(prompt.confirm(input.text.toString())) }
            .setNegativeButton("Cancel") { _, _ -> complete(prompt.dismiss()) }
            .setOnCancelListener { complete(prompt.dismiss()) }
            .show()
    }

    override fun onAuthPrompt(
        session: GeckoSession,
        prompt: GeckoSession.PromptDelegate.AuthPrompt
    ): GeckoResult<GeckoSession.PromptDelegate.PromptResponse> = promptResult { complete ->
        val activity = EnginePlugin.currentActivity()
        if (activity == null) {
            complete(prompt.dismiss())
            return@promptResult
        }
        val userInput = EditText(activity).apply {
            hint = "Username"
            setText(prompt.authOptions?.username ?: "")
        }
        val passInput = EditText(activity).apply {
            hint = "Password"
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD
        }
        val layout = LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(48, 16, 48, 0)
            addView(userInput)
            addView(passInput)
        }
        AlertDialog.Builder(activity)
            .setTitle(prompt.title)
            .setMessage(prompt.message)
            .setView(layout)
            .setPositiveButton("Sign in") { _, _ ->
                complete(prompt.confirm(userInput.text.toString(), passInput.text.toString()))
            }
            .setNegativeButton("Cancel") { _, _ -> complete(prompt.dismiss()) }
            .setOnCancelListener { complete(prompt.dismiss()) }
            .show()
    }

    override fun onChoicePrompt(
        session: GeckoSession,
        prompt: GeckoSession.PromptDelegate.ChoicePrompt
    ): GeckoResult<GeckoSession.PromptDelegate.PromptResponse> = promptResult { complete ->
        val activity = EnginePlugin.currentActivity()
        val choices = prompt.choices?.filter { !it.separator } ?: emptyList()
        if (activity == null || choices.isEmpty()) {
            complete(prompt.dismiss())
            return@promptResult
        }
        val labels = choices.map { it.label ?: "" }.toTypedArray()
        val builder = AlertDialog.Builder(activity).setTitle(prompt.title ?: prompt.message)
        if (prompt.type == GeckoSession.PromptDelegate.ChoicePrompt.Type.MULTIPLE) {
            val checked = choices.map { it.selected }.toBooleanArray()
            builder.setMultiChoiceItems(labels, checked) { _, which, isChecked ->
                checked[which] = isChecked
            }
            builder.setPositiveButton("OK") { _, _ ->
                val picked = choices.filterIndexed { i, _ -> checked[i] }.toTypedArray()
                complete(prompt.confirm(picked))
            }
            builder.setNegativeButton("Cancel") { _, _ -> complete(prompt.dismiss()) }
        } else {
            builder.setItems(labels) { _, which ->
                complete(prompt.confirm(choices[which]))
            }
        }
        builder.setOnCancelListener { complete(prompt.dismiss()) }
        builder.show()
    }

    override fun onColorPrompt(
        session: GeckoSession,
        prompt: GeckoSession.PromptDelegate.ColorPrompt
    ): GeckoResult<GeckoSession.PromptDelegate.PromptResponse> = promptResult { complete ->
        val activity = EnginePlugin.currentActivity()
        if (activity == null) {
            complete(prompt.dismiss())
            return@promptResult
        }
        val input = EditText(activity).apply { setText(prompt.defaultValue ?: "#000000") }
        AlertDialog.Builder(activity)
            .setTitle(prompt.title)
            .setView(input)
            .setPositiveButton("OK") { _, _ -> complete(prompt.confirm(input.text.toString())) }
            .setNegativeButton("Cancel") { _, _ -> complete(prompt.dismiss()) }
            .setOnCancelListener { complete(prompt.dismiss()) }
            .show()
    }

    override fun onDateTimePrompt(
        session: GeckoSession,
        prompt: GeckoSession.PromptDelegate.DateTimePrompt
    ): GeckoResult<GeckoSession.PromptDelegate.PromptResponse> = promptResult { complete ->
        val activity = EnginePlugin.currentActivity()
        if (activity == null) {
            complete(prompt.dismiss())
            return@promptResult
        }
        // Native date/time pickers return different string shapes per type;
        // a text field pre-filled with the current value keeps the exact
        // HTML format (yyyy-MM-dd / HH:mm / yyyy-MM-ddTHH:mm) round-tripping.
        val input = EditText(activity).apply { setText(prompt.defaultValue ?: "") }
        AlertDialog.Builder(activity)
            .setTitle(prompt.title)
            .setView(input)
            .setPositiveButton("OK") { _, _ -> complete(prompt.confirm(input.text.toString())) }
            .setNegativeButton("Cancel") { _, _ -> complete(prompt.dismiss()) }
            .setOnCancelListener { complete(prompt.dismiss()) }
            .show()
    }

    override fun onFilePrompt(
        session: GeckoSession,
        prompt: GeckoSession.PromptDelegate.FilePrompt
    ): GeckoResult<GeckoSession.PromptDelegate.PromptResponse> {
        val result = GeckoResult<GeckoSession.PromptDelegate.PromptResponse>()
        val mime = prompt.mimeTypes?.firstOrNull()?.takeIf { it.isNotBlank() } ?: "*/*"
        val multiple = prompt.type == GeckoSession.PromptDelegate.FilePrompt.Type.MULTIPLE
        EnginePlugin.pickFiles(mime, multiple) { uris ->
            val activity = EnginePlugin.currentActivity()
            if (activity == null || uris.isEmpty()) {
                result.complete(prompt.dismiss())
            } else if (multiple) {
                result.complete(prompt.confirm(activity, uris.toTypedArray()))
            } else {
                result.complete(prompt.confirm(activity, uris.first()))
            }
        }
        return result
    }

    override fun onPopupPrompt(
        session: GeckoSession,
        prompt: GeckoSession.PromptDelegate.PopupPrompt
    ): GeckoResult<GeckoSession.PromptDelegate.PromptResponse> =
        GeckoResult.fromValue(prompt.confirm(AllowOrDeny.ALLOW))

    override fun onRedirectPrompt(
        session: GeckoSession,
        prompt: GeckoSession.PromptDelegate.RedirectPrompt
    ): GeckoResult<GeckoSession.PromptDelegate.PromptResponse> =
        GeckoResult.fromValue(prompt.confirm(AllowOrDeny.ALLOW))

    override fun onBeforeUnloadPrompt(
        session: GeckoSession,
        prompt: GeckoSession.PromptDelegate.BeforeUnloadPrompt
    ): GeckoResult<GeckoSession.PromptDelegate.PromptResponse> = promptResult { complete ->
        val activity = EnginePlugin.currentActivity()
        if (activity == null) {
            complete(prompt.confirm(AllowOrDeny.ALLOW))
            return@promptResult
        }
        AlertDialog.Builder(activity)
            .setTitle(prompt.title)
            .setMessage("Leave this page? Changes you made may not be saved.")
            .setPositiveButton("Leave") { _, _ -> complete(prompt.confirm(AllowOrDeny.ALLOW)) }
            .setNegativeButton("Stay") { _, _ -> complete(prompt.confirm(AllowOrDeny.DENY)) }
            .setOnCancelListener { complete(prompt.confirm(AllowOrDeny.DENY)) }
            .show()
    }

    override fun onRepostConfirmPrompt(
        session: GeckoSession,
        prompt: GeckoSession.PromptDelegate.RepostConfirmPrompt
    ): GeckoResult<GeckoSession.PromptDelegate.PromptResponse> = promptResult { complete ->
        val activity = EnginePlugin.currentActivity()
        if (activity == null) {
            complete(prompt.dismiss())
            return@promptResult
        }
        AlertDialog.Builder(activity)
            .setTitle(prompt.title)
            .setMessage("Resend the form data?")
            .setPositiveButton("Resend") { _, _ -> complete(prompt.confirm(AllowOrDeny.ALLOW)) }
            .setNegativeButton("Cancel") { _, _ -> complete(prompt.dismiss()) }
            .setOnCancelListener { complete(prompt.dismiss()) }
            .show()
    }

    override fun onSharePrompt(
        session: GeckoSession,
        prompt: GeckoSession.PromptDelegate.SharePrompt
    ): GeckoResult<GeckoSession.PromptDelegate.PromptResponse> {
        val text = listOfNotNull(prompt.text, prompt.uri).joinToString("\n")
        EnginePlugin.shareText(text)
        return GeckoResult.fromValue(prompt.dismiss())
    }

    override fun onFolderUploadPrompt(
        session: GeckoSession,
        prompt: GeckoSession.PromptDelegate.FolderUploadPrompt
    ): GeckoResult<GeckoSession.PromptDelegate.PromptResponse> =
        // Folder upload is not supported; deny explicitly instead of hanging.
        GeckoResult.fromValue(prompt.confirm(AllowOrDeny.DENY))

    override fun onLoginSave(
        session: GeckoSession,
        request: GeckoSession.PromptDelegate.AutocompleteRequest<Autocomplete.LoginSaveOption>
    ): GeckoResult<GeckoSession.PromptDelegate.PromptResponse> {
        // Netline has its own password manager in Dart: forward the login as
        // an event (host/username per SPEC, password included so Dart can
        // actually save it — it never leaves the device) and dismiss the
        // Gecko autofill save so credentials are not stored twice.
        val entry = request.options?.firstOrNull()?.value
        if (entry != null) {
            emit(
                "loginForm",
                mapOf(
                    "host" to hostOf(entry.origin).ifBlank { entry.origin ?: "" },
                    "username" to (entry.username ?: ""),
                    "password" to (entry.password ?: ""),
                    "origin" to (entry.origin ?: "")
                )
            )
        }
        return GeckoResult.fromValue(request.dismiss())
    }

    // Remaining autocomplete prompts (address / credit card / login select /
    // identity credential / certificate): Netline does not use Gecko's
    // autofill storage, so dismiss explicitly rather than leaving them hanging.
    override fun onAddressSave(
        session: GeckoSession,
        request: GeckoSession.PromptDelegate.AutocompleteRequest<Autocomplete.AddressSaveOption>
    ): GeckoResult<GeckoSession.PromptDelegate.PromptResponse> =
        GeckoResult.fromValue(request.dismiss())

    override fun onCreditCardSave(
        session: GeckoSession,
        request: GeckoSession.PromptDelegate.AutocompleteRequest<Autocomplete.CreditCardSaveOption>
    ): GeckoResult<GeckoSession.PromptDelegate.PromptResponse> =
        GeckoResult.fromValue(request.dismiss())

    override fun onLoginSelect(
        session: GeckoSession,
        request: GeckoSession.PromptDelegate.AutocompleteRequest<Autocomplete.LoginSelectOption>
    ): GeckoResult<GeckoSession.PromptDelegate.PromptResponse> =
        GeckoResult.fromValue(request.dismiss())

    override fun onCreditCardSelect(
        session: GeckoSession,
        request: GeckoSession.PromptDelegate.AutocompleteRequest<Autocomplete.CreditCardSelectOption>
    ): GeckoResult<GeckoSession.PromptDelegate.PromptResponse> =
        GeckoResult.fromValue(request.dismiss())

    override fun onAddressSelect(
        session: GeckoSession,
        request: GeckoSession.PromptDelegate.AutocompleteRequest<Autocomplete.AddressSelectOption>
    ): GeckoResult<GeckoSession.PromptDelegate.PromptResponse> =
        GeckoResult.fromValue(request.dismiss())

    override fun onRequestCertificate(
        session: GeckoSession,
        prompt: GeckoSession.PromptDelegate.CertificateRequest
    ): GeckoResult<GeckoSession.PromptDelegate.PromptResponse> =
        GeckoResult.fromValue(prompt.dismiss())

    // Kept for completeness with the JSON helpers; shield events arrive via
    // EnginePlugin, not through session delegates.
    @Suppress("unused")
    private fun debugJson(): String = JSONObject().put("tab", tab.id).toString()
}
