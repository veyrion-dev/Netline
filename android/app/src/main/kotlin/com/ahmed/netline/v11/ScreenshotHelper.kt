package com.ahmed.netline.v11

import android.app.Activity
import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Rect
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.view.PixelCopy
import android.view.View
import android.view.Window
import java.io.File
import java.io.FileOutputStream

/**
 * Screenshot capture (PixelCopy, API 26+) and PNG saving to Downloads.
 *
 * PixelCopy captures what is actually on screen, including SurfaceView /
 * GeckoView content that View.draw() would miss — use [captureWindow] or
 * [captureViewInWindow] for web pages. [captureView] (canvas draw) is the
 * fallback for plain Android views only.
 *
 * Saving: API 29+ goes through MediaStore.Downloads (no permission).
 * API 26-28 writes to the public Downloads folder and needs
 * WRITE_EXTERNAL_STORAGE with android:maxSdkVersion="28" in the manifest
 * plus a runtime grant — only add that if pre-29 saving must work.
 */
object ScreenshotHelper {

    private val mainHandler = Handler(Looper.getMainLooper())

    /**
     * Capture the whole [window] with PixelCopy.
     * [onResult] runs on the main thread with the bitmap, or null on failure
     * (e.g. secure/protected content, window not yet drawn).
     */
    fun captureWindow(window: Window, onResult: (Bitmap?) -> Unit) {
        val decor = window.decorView
        if (decor.width <= 0 || decor.height <= 0) {
            onResult(null)
            return
        }
        val bitmap = Bitmap.createBitmap(decor.width, decor.height, Bitmap.Config.ARGB_8888)
        try {
            PixelCopy.request(window, bitmap, { result ->
                onResult(if (result == PixelCopy.SUCCESS) bitmap else null)
            }, mainHandler)
        } catch (e: IllegalArgumentException) {
            onResult(null)
        }
    }

    /** Capture just [view]'s on-screen area of [activity]'s window. */
    fun captureViewInWindow(activity: Activity, view: View, onResult: (Bitmap?) -> Unit) {
        if (view.width <= 0 || view.height <= 0) {
            onResult(null)
            return
        }
        val location = IntArray(2)
        view.getLocationInWindow(location)
        val rect = Rect(
            location[0], location[1],
            location[0] + view.width, location[1] + view.height
        )
        val bitmap = Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)
        try {
            PixelCopy.request(activity.window, rect, bitmap, { result ->
                onResult(if (result == PixelCopy.SUCCESS) bitmap else null)
            }, mainHandler)
        } catch (e: IllegalArgumentException) {
            onResult(null)
        }
    }

    /**
     * Draw [view] into a bitmap synchronously (plain views only; web/Surface
     * content comes out blank — prefer the PixelCopy variants for pages).
     */
    fun captureView(view: View): Bitmap? {
        if (view.width <= 0 || view.height <= 0) return null
        val bitmap = Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)
        view.draw(Canvas(bitmap))
        return bitmap
    }

    /**
     * Save [bitmap] as PNG into Downloads/Netline.
     * Returns the content Uri (API 29+) or file Uri (older), null on failure.
     * Blocking I/O — call off the main thread. [displayName] gets ".png"
     * appended when missing.
     */
    fun savePngToDownloads(context: Context, bitmap: Bitmap, displayName: String): Uri? {
        val name = if (displayName.endsWith(".png", ignoreCase = true)) {
            displayName
        } else {
            "$displayName.png"
        }
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            saveViaMediaStore(context, bitmap, name)
        } else {
            saveToPublicDownloads(bitmap, name)
        }
    }

    /** API 29+: insert into MediaStore.Downloads under Download/Netline. */
    private fun saveViaMediaStore(context: Context, bitmap: Bitmap, name: String): Uri? {
        val resolver = context.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.Downloads.DISPLAY_NAME, name)
            put(MediaStore.Downloads.MIME_TYPE, "image/png")
            put(
                MediaStore.Downloads.RELATIVE_PATH,
                Environment.DIRECTORY_DOWNLOADS + "/Netline"
            )
            put(MediaStore.Downloads.IS_PENDING, 1)
        }
        val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
            ?: return null
        return try {
            resolver.openOutputStream(uri)?.use { out ->
                if (!bitmap.compress(Bitmap.CompressFormat.PNG, 100, out)) {
                    throw IllegalStateException("PNG compress failed")
                }
            } ?: throw IllegalStateException("no output stream")
            values.clear()
            values.put(MediaStore.Downloads.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
            uri
        } catch (e: Exception) {
            resolver.delete(uri, null, null)
            null
        }
    }

    /** API 26-28 fallback: plain file in public Downloads/Netline. */
    @Suppress("DEPRECATION") // getExternalStoragePublicDirectory: pre-29 only
    private fun saveToPublicDownloads(bitmap: Bitmap, name: String): Uri? {
        return try {
            val dir = File(
                Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS),
                "Netline"
            )
            if (!dir.exists() && !dir.mkdirs()) return null
            val file = File(dir, name)
            FileOutputStream(file).use { out ->
                if (!bitmap.compress(Bitmap.CompressFormat.PNG, 100, out)) return null
            }
            Uri.fromFile(file)
        } catch (e: Exception) {
            null
        }
    }
}
