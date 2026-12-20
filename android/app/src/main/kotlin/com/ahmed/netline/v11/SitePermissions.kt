package com.ahmed.netline.v11

import android.content.Context

/**
 * Persisted per-site permission decisions consulted by Gecko delegates.
 * Values are deliberately small and explicit: "allow", "deny", or absent
 * (ask). Autoplay has a global default plus optional per-host overrides.
 */
object SitePermissions {
    private const val PREFS = "netline_site_permissions"
    private const val AUTOPLAY_DEFAULT = "__autoplay_default__"

    private fun prefs(context: Context) =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun key(host: String, permission: String) =
        "${host.lowercase()}|${permission.lowercase()}"

    /** Returns true=allow, false=deny, null=ask. Parent-domain rules apply. */
    fun decision(context: Context, host: String, permission: String): Boolean? {
        var candidate = host.lowercase()
        while (candidate.isNotBlank()) {
            when (prefs(context).getString(key(candidate, permission), null)) {
                "allow" -> return true
                "deny" -> return false
            }
            val dot = candidate.indexOf('.')
            if (dot < 0) break
            candidate = candidate.substring(dot + 1)
        }
        return null
    }

    fun setDecision(
        context: Context,
        host: String,
        permission: String,
        decision: String?
    ) {
        val editor = prefs(context).edit()
        if (decision == "allow" || decision == "deny") {
            editor.putString(key(host, permission), decision)
        } else {
            editor.remove(key(host, permission))
        }
        editor.apply()
    }

    fun list(context: Context): List<Map<String, Any?>> =
        prefs(context).all.entries
            .filter { it.key.contains('|') && (it.value == "allow" || it.value == "deny") }
            .map {
                val parts = it.key.split('|', limit = 2)
                mapOf(
                    "host" to parts[0],
                    "permission" to parts.getOrElse(1) { "" },
                    "decision" to it.value.toString()
                )
            }
            .sortedWith(compareBy({ it["host"].toString() }, { it["permission"].toString() }))

    fun clear(context: Context) {
        val editor = prefs(context).edit()
        prefs(context).all.keys.filter { it.contains('|') }.forEach(editor::remove)
        editor.apply()
    }

    fun autoplayDefault(context: Context): Boolean =
        prefs(context).getBoolean(AUTOPLAY_DEFAULT, false)

    fun setAutoplayDefault(context: Context, allowed: Boolean) {
        prefs(context).edit().putBoolean(AUTOPLAY_DEFAULT, allowed).apply()
    }

    fun autoplayAllowed(context: Context, host: String): Boolean =
        decision(context, host, "autoplay") ?: autoplayDefault(context)
}
