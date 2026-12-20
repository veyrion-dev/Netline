package com.ahmed.netline.v11

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.net.Uri
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat

/**
 * Home-screen shortcuts for saved sites (pinned shortcuts, API 26+).
 *
 * Uses ShortcutManagerCompat from androidx.core (already a dependency).
 * Tapping a shortcut fires ACTION_VIEW for the URL restricted to Netline's
 * package, so it lands in MainActivity's existing VIEW intent-filter and
 * EnginePlugin.handleIntent — no manifest change needed.
 */
object ShortcutHelper {

    /** True when the current launcher accepts pinned shortcut requests. */
    fun isPinSupported(context: Context): Boolean =
        ShortcutManagerCompat.isRequestPinShortcutSupported(context)

    /**
     * Ask the launcher to pin a shortcut for [url] titled [title].
     * [letter]/[colorArgb] drive the generated icon (site initial on a
     * coloured disc). Returns false when the launcher doesn't support
     * pinning; true means the request was sent (the launcher may still
     * show its own confirmation, and the user can decline there).
     */
    fun requestPinSiteShortcut(
        context: Context,
        url: String,
        title: String,
        letter: String,
        colorArgb: Int
    ): Boolean {
        if (!isPinSupported(context)) return false
        val shortcut = buildShortcut(context, url, title, letter, colorArgb)
        return ShortcutManagerCompat.requestPinShortcut(context, shortcut, null)
    }

    /**
     * Add/replace a dynamic shortcut (long-press app icon menu) for [url].
     * Returns false if the system refused (e.g. too many shortcuts).
     */
    fun addDynamicSiteShortcut(
        context: Context,
        url: String,
        title: String,
        letter: String,
        colorArgb: Int
    ): Boolean {
        val shortcut = buildShortcut(context, url, title, letter, colorArgb)
        return ShortcutManagerCompat.pushDynamicShortcut(context, shortcut)
    }

    /** Remove the dynamic shortcut previously added for [url]. */
    fun removeDynamicSiteShortcut(context: Context, url: String) {
        ShortcutManagerCompat.removeDynamicShortcuts(context, listOf(shortcutId(url)))
    }

    /** Stable shortcut id for a URL (same URL = same shortcut). */
    fun shortcutId(url: String): String = "site-" + url.hashCode().toUInt().toString(16)

    /** Build the ShortcutInfoCompat shared by pinned and dynamic shortcuts. */
    private fun buildShortcut(
        context: Context,
        url: String,
        title: String,
        letter: String,
        colorArgb: Int
    ): ShortcutInfoCompat {
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url))
            .setPackage(context.packageName)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            .putExtra("netline_standalone", true)
        val label = title.ifBlank { url }
        return ShortcutInfoCompat.Builder(context, shortcutId(url))
            .setShortLabel(label.take(25))
            .setLongLabel(label)
            .setIcon(IconCompat.createWithBitmap(generateIconBitmap(letter, colorArgb)))
            .setIntent(intent)
            .build()
    }

    /**
     * Generate a shortcut icon: [letter] (first character, upper-cased)
     * in white centred on a filled circle of [colorArgb].
     * [sizePx] 192 matches xxxhdpi launcher icon size.
     */
    fun generateIconBitmap(letter: String, colorArgb: Int, sizePx: Int = 192): Bitmap {
        val bitmap = Bitmap.createBitmap(sizePx, sizePx, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val circlePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = colorArgb
            style = Paint.Style.FILL
        }
        val radius = sizePx / 2f
        canvas.drawCircle(radius, radius, radius, circlePaint)

        val text = letter.trim().firstOrNull()?.uppercase() ?: "N"
        val textPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.WHITE
            textAlign = Paint.Align.CENTER
            textSize = sizePx * 0.52f
            isFakeBoldText = true
        }
        val bounds = Rect()
        textPaint.getTextBounds(text, 0, text.length, bounds)
        val y = radius + bounds.height() / 2f - bounds.bottom
        canvas.drawText(text, radius, y, textPaint)
        return bitmap
    }
}
