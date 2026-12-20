package com.ahmed.netline.engine

import android.os.Handler
import android.os.Looper
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject
import java.net.URI
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Main-thread handler shared by the whole engine layer. */
internal val mainHandler = Handler(Looper.getMainLooper())

internal fun onMain(block: () -> Unit) {
    if (Looper.myLooper() == Looper.getMainLooper()) block() else mainHandler.post(block)
}

internal fun hostOf(url: String?): String {
    if (url.isNullOrBlank()) return ""
    return try {
        URI(url).host?.lowercase() ?: ""
    } catch (e: Exception) {
        ""
    }
}

/** Convert Flutter-channel values (Map/List/String/Number/Boolean) to JSONObject. */
internal fun mapToJson(value: Any?): Any? = when (value) {
    null -> JSONObject.NULL
    is Map<*, *> -> JSONObject().apply {
        for ((k, v) in value) put(k.toString(), mapToJson(v))
    }
    is List<*> -> JSONArray().apply { for (v in value) put(mapToJson(v)) }
    is Array<*> -> JSONArray().apply { for (v in value) put(mapToJson(v)) }
    else -> value
}

/** Convert JSONObject/JSONArray/scalars coming from GeckoView into channel-safe values. */
internal fun jsonToMap(value: Any?): Any? = when (value) {
    null, JSONObject.NULL -> null
    is JSONObject -> {
        val out = HashMap<String, Any?>()
        val keys = value.keys()
        while (keys.hasNext()) {
            val k = keys.next()
            out[k] = jsonToMap(value.opt(k))
        }
        out
    }
    is JSONArray -> {
        val out = ArrayList<Any?>(value.length())
        for (i in 0 until value.length()) out.add(jsonToMap(value.opt(i)))
        out
    }
    is Number, is Boolean, is String -> value
    else -> value.toString()
}

/**
 * AES-256-GCM with a non-exportable Android Keystore key.
 * Wire format: base64( iv[12] || ciphertext+tag ).
 */
internal object KeystoreCrypto {
    private const val ALIAS = "netline_master_key"
    private const val TRANSFORMATION = "AES/GCM/NoPadding"

    private fun key(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getEntry(ALIAS, null) as? KeyStore.SecretKeyEntry)?.let { return it.secretKey }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec.Builder(
                ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build()
        )
        return generator.generateKey()
    }

    fun encrypt(plain: String): String {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, key())
        val iv = cipher.iv
        val body = cipher.doFinal(plain.toByteArray(Charsets.UTF_8))
        return Base64.encodeToString(iv + body, Base64.NO_WRAP)
    }

    fun decrypt(cipherText: String): String {
        val raw = Base64.decode(cipherText, Base64.NO_WRAP)
        require(raw.size > 12) { "ciphertext too short" }
        val iv = raw.copyOfRange(0, 12)
        val body = raw.copyOfRange(12, raw.size)
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, iv))
        return String(cipher.doFinal(body), Charsets.UTF_8)
    }
}
