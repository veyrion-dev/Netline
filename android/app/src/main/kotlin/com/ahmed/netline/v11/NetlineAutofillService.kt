package com.ahmed.netline.v11

import android.app.assist.AssistStructure
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.CancellationSignal
import android.service.autofill.AutofillService
import android.service.autofill.Dataset
import android.service.autofill.FillCallback
import android.service.autofill.FillRequest
import android.service.autofill.FillResponse
import android.service.autofill.SaveCallback
import android.service.autofill.SaveInfo
import android.service.autofill.SaveRequest
import android.text.InputType
import android.view.View
import android.view.autofill.AutofillId
import android.widget.RemoteViews
import com.ahmed.netline.engine.KeystoreCrypto
import org.json.JSONArray
import org.json.JSONObject

/** One credential in Netline's vault (mirrors the Dart vault JSON shape). */
data class VaultEntry(
    val host: String,
    val username: String,
    val password: String,
    val updated: Long = 0L
)

/**
 * Integration point between the system autofill service and Netline's
 * password vault. The service never stores plaintext itself; it only asks
 * the bridge for entries and hands new ones back for encrypted storage.
 *
 * The default [SharedPrefsVaultBridge] reads the exact store the Flutter
 * side already uses, so no Dart change is needed for basic operation.
 * Swap [NetlineAutofillService.bridge] if the vault storage ever moves.
 */
interface VaultBridge {
    /** All vault entries, decrypted in memory only. Empty on any failure. */
    fun load(context: Context): List<VaultEntry>

    /** Persist the full entry list (encrypted). True on success. */
    fun save(context: Context, entries: List<VaultEntry>): Boolean
}

/**
 * Default bridge over the existing vault:
 *  - shared_preferences file "FlutterSharedPreferences",
 *    key "flutter.passwords_vault_enc" (plugin prefix + Dart `_vaultKey`),
 *  - value = KeystoreCrypto ciphertext (AES-256-GCM, Android Keystore key
 *    "netline_master_key") of a JSON list of {host, username, password,
 *    updated} — exactly what `storeSetSecretList` writes in Dart.
 *
 * [KeystoreCrypto] is `internal` in com.ahmed.netline.engine; same Gradle
 * module, so it is visible here. If it is ever renamed/moved, this file is
 * the one place to update.
 *
 * Security: datasets are authentication-gated. Android receives only a
 * label before the user passes biometric/device-credential authentication
 * in [AutofillUnlockActivity]; credential values are built afterwards.
 */
object SharedPrefsVaultBridge : VaultBridge {

    private const val PREFS_FILE = "FlutterSharedPreferences"
    private const val VAULT_KEY = "flutter.passwords_vault_enc"

    override fun load(context: Context): List<VaultEntry> {
        return try {
            val cipher = context
                .getSharedPreferences(PREFS_FILE, Context.MODE_PRIVATE)
                .getString(VAULT_KEY, null)
            if (cipher.isNullOrEmpty()) return emptyList()
            val array = JSONArray(KeystoreCrypto.decrypt(cipher))
            List(array.length()) { i ->
                val o = array.getJSONObject(i)
                VaultEntry(
                    host = o.optString("host").lowercase(),
                    username = o.optString("username"),
                    password = o.optString("password"),
                    updated = o.optLong("updated")
                )
            }
        } catch (e: Exception) {
            emptyList() // never crash the autofill flow; just offer nothing
        }
    }

    override fun save(context: Context, entries: List<VaultEntry>): Boolean {
        return try {
            val array = JSONArray()
            for (e in entries) {
                array.put(
                    JSONObject()
                        .put("host", e.host)
                        .put("username", e.username)
                        .put("password", e.password)
                        .put("updated", e.updated)
                )
            }
            val cipher = KeystoreCrypto.encrypt(array.toString())
            context.getSharedPreferences(PREFS_FILE, Context.MODE_PRIVATE)
                .edit().putString(VAULT_KEY, cipher).apply()
            true
        } catch (e: Exception) {
            false
        }
    }
}

/**
 * System-wide autofill provider (API 26+) backed by Netline's vault.
 *
 * Manifest entry needed:
 *   <service android:name=".v11.NetlineAutofillService"
 *       android:exported="true"
 *       android:label="Netline"
 *       android:permission="android.permission.BIND_AUTOFILL_SERVICE">
 *       <intent-filter>
 *           <action android:name="android.service.autofill.AutofillService"/>
 *       </intent-filter>
 *       <meta-data android:name="android.autofill"
 *           android:resource="@xml/autofill_service"/>
 *   </service>
 * plus res/xml/autofill_service.xml:
 *   <autofill-service xmlns:android="http://schemas.android.com/apk/res/android"
 *       android:settingsActivity="com.ahmed.netline.MainActivity"/>
 * The user must also pick Netline under Settings > Autofill service;
 * nothing here can force that.
 *
 * Matching: web forms match by webDomain (exact or subdomain, same rule as
 * the Dart passwords screen); native apps match entries whose host equals
 * the app package name (that is also what onSaveRequest stores for them).
 */
class NetlineAutofillService : AutofillService() {

    companion object {
        /** Vault access point; replaceable by the coordinator/tests. */
        @Volatile
        var bridge: VaultBridge = SharedPrefsVaultBridge
    }

    /** Parsed view of one assist structure: field ids + origin. */
    private class FormFields(
        val usernameId: AutofillId?,
        val passwordId: AutofillId?,
        val usernameValue: String,
        val passwordValue: String,
        val webDomain: String?,
        val packageName: String?
    )

    override fun onFillRequest(
        request: FillRequest,
        cancellationSignal: CancellationSignal,
        callback: FillCallback
    ) {
        try {
            val structure = request.fillContexts.lastOrNull()?.structure
            if (structure == null) {
                callback.onSuccess(null)
                return
            }
            val form = parse(structure)
            if (form.usernameId == null && form.passwordId == null) {
                callback.onSuccess(null)
                return
            }
            val entries = bridge.load(this).filter { matches(it, form) }
            // SaveInfo even with zero datasets, so Android offers to save
            // new credentials typed into this form.
            val saveInfo = buildSaveInfo(form)
            if (entries.isEmpty() && saveInfo == null) {
                callback.onSuccess(null)
                return
            }
            val response = FillResponse.Builder()
            for (entry in entries) {
                response.addDataset(buildDataset(entry, form))
            }
            saveInfo?.let { response.setSaveInfo(it) }
            callback.onSuccess(response.build())
        } catch (e: Exception) {
            callback.onFailure(null)
        }
    }

    override fun onSaveRequest(request: SaveRequest, callback: SaveCallback) {
        try {
            val structure = request.fillContexts.lastOrNull()?.structure
            if (structure == null) {
                callback.onFailure(null)
                return
            }
            val form = parse(structure)
            val host = (form.webDomain ?: form.packageName)?.lowercase().orEmpty()
            if (host.isEmpty() || form.passwordValue.isEmpty()) {
                callback.onFailure(null)
                return
            }
            val entries = bridge.load(this).toMutableList()
            val index = entries.indexOfFirst {
                it.host == host && it.username == form.usernameValue
            }
            val entry = VaultEntry(
                host = host,
                username = form.usernameValue,
                password = form.passwordValue,
                updated = System.currentTimeMillis()
            )
            if (index >= 0) entries[index] = entry else entries.add(0, entry)
            if (bridge.save(this, entries)) callback.onSuccess()
            else callback.onFailure(null)
        } catch (e: Exception) {
            callback.onFailure(null)
        }
    }

    /** Walk the structure collecting username/password fields and origin. */
    private fun parse(structure: AssistStructure): FormFields {
        var usernameId: AutofillId? = null
        var passwordId: AutofillId? = null
        var usernameValue = ""
        var passwordValue = ""
        var webDomain: String? = null

        fun visit(node: AssistStructure.ViewNode) {
            if (webDomain == null && !node.webDomain.isNullOrBlank()) {
                webDomain = node.webDomain
            }
            val id = node.autofillId
            if (id != null) {
                val hints = node.autofillHints?.toList().orEmpty()
                val value = node.autofillValue?.takeIf { it.isText }?.textValue?.toString()
                    ?: node.text?.toString().orEmpty()
                when {
                    View.AUTOFILL_HINT_PASSWORD in hints ||
                        isPasswordInput(node.inputType) -> {
                        if (passwordId == null) {
                            passwordId = id
                            passwordValue = value
                        }
                    }
                    View.AUTOFILL_HINT_USERNAME in hints ||
                        View.AUTOFILL_HINT_EMAIL_ADDRESS in hints -> {
                        if (usernameId == null) {
                            usernameId = id
                            usernameValue = value
                        }
                    }
                }
            }
            for (i in 0 until node.childCount) visit(node.getChildAt(i))
        }

        for (i in 0 until structure.windowNodeCount) {
            visit(structure.getWindowNodeAt(i).rootViewNode)
        }
        return FormFields(
            usernameId, passwordId, usernameValue, passwordValue,
            webDomain, structure.activityComponent?.packageName
        )
    }

    /** True for password-style input types (fallback when hints are absent). */
    private fun isPasswordInput(inputType: Int): Boolean {
        val variation = inputType and InputType.TYPE_MASK_VARIATION
        return variation == InputType.TYPE_TEXT_VARIATION_PASSWORD ||
            variation == InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD ||
            variation == InputType.TYPE_NUMBER_VARIATION_PASSWORD
    }

    /** Vault entry matches this form's site (web) or app (native). */
    private fun matches(entry: VaultEntry, form: FormFields): Boolean {
        val domain = form.webDomain?.lowercase()
        if (!domain.isNullOrEmpty()) {
            return domain == entry.host ||
                domain.endsWith(".${entry.host}") ||
                entry.host.endsWith(".$domain")
        }
        val pkg = form.packageName ?: return false
        return entry.host == pkg
    }

    /** One selectable, authentication-gated credential row. */
    private fun buildDataset(entry: VaultEntry, form: FormFields): Dataset {
        val label = if (entry.username.isNotEmpty()) {
            "${entry.username}  ·  ${entry.host}"
        } else {
            entry.host
        }
        val presentation = RemoteViews(packageName, android.R.layout.simple_list_item_1)
            .apply { setTextViewText(android.R.id.text1, label) }
        val authIntent = Intent(this, AutofillUnlockActivity::class.java).apply {
            // Unique data URI: PendingIntent identity ignores extras, so two
            // entries must not collapse into one pending intent.
            data = Uri.parse(
                "netline-autofill://${entry.host}/${entry.username.hashCode()}"
            )
            putExtra(AutofillUnlockActivity.EXTRA_HOST, entry.host)
            putExtra(AutofillUnlockActivity.EXTRA_USERNAME, entry.username)
            form.usernameId?.let {
                putExtra(AutofillUnlockActivity.EXTRA_USERNAME_ID, it)
            }
            form.passwordId?.let {
                putExtra(AutofillUnlockActivity.EXTRA_PASSWORD_ID, it)
            }
        }
        val sender = PendingIntent.getActivity(
            this,
            (entry.host + "|" + entry.username).hashCode(),
            authIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        ).intentSender
        return Dataset.Builder(presentation)
            .setAuthentication(sender)
            .build()
    }

    /** SaveInfo so Android prompts to save credentials from this form. */
    private fun buildSaveInfo(form: FormFields): SaveInfo? {
        val ids = listOfNotNull(form.usernameId, form.passwordId)
        if (ids.isEmpty() || form.passwordId == null) return null
        var type = SaveInfo.SAVE_DATA_TYPE_PASSWORD
        if (form.usernameId != null) type = type or SaveInfo.SAVE_DATA_TYPE_USERNAME
        return SaveInfo.Builder(type, ids.toTypedArray()).build()
    }
}
