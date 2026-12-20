package com.ahmed.netline.v11

import android.graphics.Bitmap
import androidx.camera.core.ImageProxy
import com.google.zxing.BarcodeFormat
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.MultiFormatReader
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.RGBLuminanceSource
import com.google.zxing.common.HybridBinarizer
import java.nio.ByteBuffer

/**
 * QR decoding with ZXing core (pure Java, no native code).
 *
 * Requires: `implementation("com.google.zxing:core:3.5.4")`.
 * All functions return the decoded text, or null when no QR code is found.
 * Call them off the main thread.
 */
object QrDecode {

    private val hints: Map<DecodeHintType, Any> = mapOf(
        DecodeHintType.POSSIBLE_FORMATS to listOf(BarcodeFormat.QR_CODE),
        DecodeHintType.TRY_HARDER to true
    )

    /** Decode a QR code from a still [bitmap] (e.g. a picked/shared image). */
    fun decodeBitmap(bitmap: Bitmap): String? {
        val width = bitmap.width
        val height = bitmap.height
        if (width <= 0 || height <= 0) return null
        val pixels = IntArray(width * height)
        bitmap.getPixels(pixels, 0, width, 0, 0, width, height)
        val source = RGBLuminanceSource(width, height, pixels)
        return decodeSource(source) ?: decodeSource(source.invert())
    }

    /**
     * Decode a QR code from a CameraX analysis frame (YUV_420_888).
     * Uses only the Y (luminance) plane, honours row/pixel strides and the
     * frame rotation. Does NOT close [image]; the caller owns it.
     */
    fun decodeImageProxy(image: ImageProxy): String? {
        if (image.planes.isEmpty()) return null
        val plane = image.planes[0]
        val yBytes = planeToBytes(plane.buffer, image.width, image.height,
            plane.rowStride, plane.pixelStride)
        val rotation = image.imageInfo.rotationDegrees
        val (data, w, h) = rotateLuminance(yBytes, image.width, image.height, rotation)
        val source = PlanarYUVLuminanceSource(data, w, h, 0, 0, w, h, false)
        return decodeSource(source) ?: decodeSource(source.invert())
    }

    /** Run ZXing on one luminance source; null on any decode failure. */
    private fun decodeSource(source: com.google.zxing.LuminanceSource): String? {
        return try {
            val binary = BinaryBitmap(HybridBinarizer(source))
            MultiFormatReader().decode(binary, hints).text
        } catch (e: Exception) {
            null // NotFound / Checksum / Format — all mean "no QR here"
        }
    }

    /** Copy a Y plane into a tightly packed width*height byte array. */
    private fun planeToBytes(
        buffer: ByteBuffer,
        width: Int,
        height: Int,
        rowStride: Int,
        pixelStride: Int
    ): ByteArray {
        val out = ByteArray(width * height)
        val row = ByteArray(rowStride)
        buffer.rewind()
        for (y in 0 until height) {
            val remaining = buffer.remaining()
            if (remaining <= 0) break
            val toRead = minOf(rowStride, remaining)
            buffer.get(row, 0, toRead)
            if (pixelStride == 1) {
                System.arraycopy(row, 0, out, y * width, minOf(width, toRead))
            } else {
                var x = 0
                var i = 0
                while (x < width && i < toRead) {
                    out[y * width + x] = row[i]
                    x++
                    i += pixelStride
                }
            }
        }
        return out
    }

    /** Rotate a luminance array by 0/90/180/270 degrees; returns data+w+h. */
    private fun rotateLuminance(
        data: ByteArray,
        width: Int,
        height: Int,
        rotationDegrees: Int
    ): Triple<ByteArray, Int, Int> {
        return when (((rotationDegrees % 360) + 360) % 360) {
            90 -> {
                val out = ByteArray(data.size)
                for (y in 0 until height) for (x in 0 until width) {
                    out[x * height + (height - 1 - y)] = data[y * width + x]
                }
                Triple(out, height, width)
            }
            180 -> {
                val out = ByteArray(data.size)
                for (i in data.indices) out[data.size - 1 - i] = data[i]
                Triple(out, width, height)
            }
            270 -> {
                val out = ByteArray(data.size)
                for (y in 0 until height) for (x in 0 until width) {
                    out[(width - 1 - x) * height + y] = data[y * width + x]
                }
                Triple(out, height, width)
            }
            else -> Triple(data, width, height)
        }
    }
}
