package com.ahmed.netline.v11

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.RectF
import android.graphics.pdf.PdfDocument
import android.graphics.pdf.PdfRenderer
import android.os.Bundle
import android.os.CancellationSignal
import android.os.ParcelFileDescriptor
import android.print.PageRange
import android.print.PrintAttributes
import android.print.PrintDocumentAdapter
import android.print.PrintDocumentInfo
import android.print.PrintManager
import java.io.File
import java.io.FileOutputStream
import java.io.OutputStream

/**
 * Printing / saving PDFs and viewing PDFs.
 *
 * Notes for integration:
 *  - GeckoView has no WebView-style `createPrintDocumentAdapter`, so the
 *    caller supplies the [PrintDocumentAdapter] — e.g. [BitmapPagesAdapter]
 *    over page screenshots, or a future Gecko print adapter if one appears.
 *  - An arbitrary PrintDocumentAdapter can only be rendered by the system
 *    print dialog (its Layout/Write callbacks have package-private
 *    constructors, so app code cannot drive an adapter directly). The
 *    dialog includes "Save as PDF". For silent save-to-file use
 *    [writeBitmapsToPdf] / [BitmapPagesAdapter.writeTo].
 *  - No manifest entries or permissions needed.
 */
object PdfPrintHelper {

    /** Open the system print dialog (includes "Save as PDF") for [adapter]. */
    fun print(context: Context, jobName: String, adapter: PrintDocumentAdapter) {
        val manager = context.getSystemService(Context.PRINT_SERVICE) as PrintManager
        manager.print(jobName, adapter, null)
    }

    /**
     * Write page [bitmaps] as a PDF [file] directly, no dialog.
     * A4 unless [attributes] says otherwise. Blocking I/O — call off the
     * main thread. Returns false on failure. Bitmaps are not recycled.
     */
    fun writeBitmapsToPdf(
        bitmaps: List<Bitmap>,
        file: File,
        attributes: PrintAttributes = a4Attributes()
    ): Boolean {
        return try {
            FileOutputStream(file).use { out ->
                writeBitmapsToStream(bitmaps, out, attributes)
            }
            true
        } catch (e: Exception) {
            false
        }
    }

    /** A4 at 300 dpi, no margins — the default page setup. */
    fun a4Attributes(): PrintAttributes = PrintAttributes.Builder()
        .setMediaSize(PrintAttributes.MediaSize.ISO_A4)
        .setResolution(PrintAttributes.Resolution("netline", "netline", 300, 300))
        .setMinMargins(PrintAttributes.Margins.NO_MARGINS)
        .build()

    /** Render bitmaps into a PdfDocument written to [out]. */
    internal fun writeBitmapsToStream(
        bitmaps: List<Bitmap>,
        out: OutputStream,
        attributes: PrintAttributes,
        isCancelled: () -> Boolean = { false }
    ) {
        val document = PdfDocument()
        try {
            val pageWidth = pageWidthPoints(attributes)
            val pageHeight = pageHeightPoints(attributes)
            bitmaps.forEachIndexed { index, bitmap ->
                if (isCancelled()) throw InterruptedException("cancelled")
                val pageInfo = PdfDocument.PageInfo.Builder(
                    pageWidth, pageHeight, index
                ).create()
                val page = document.startPage(pageInfo)
                drawFitted(page.canvas, bitmap, pageWidth, pageHeight)
                document.finishPage(page)
            }
            document.writeTo(out)
        } finally {
            document.close()
        }
    }

    /** Draw [bitmap] scaled to fit the page, centred, on white. */
    private fun drawFitted(canvas: Canvas, bitmap: Bitmap, pageW: Int, pageH: Int) {
        canvas.drawColor(Color.WHITE)
        val scale = minOf(
            pageW.toFloat() / bitmap.width,
            pageH.toFloat() / bitmap.height
        )
        val w = bitmap.width * scale
        val h = bitmap.height * scale
        val left = (pageW - w) / 2f
        val top = (pageH - h) / 2f
        canvas.drawBitmap(bitmap, null, RectF(left, top, left + w, top + h), null)
    }

    /** Page width in PDF points (1/72 inch) from print attributes. */
    private fun pageWidthPoints(attrs: PrintAttributes): Int {
        val mils = attrs.mediaSize?.widthMils ?: 8270 // A4
        return (mils * 72 / 1000).coerceAtLeast(1)
    }

    /** Page height in PDF points (1/72 inch) from print attributes. */
    private fun pageHeightPoints(attrs: PrintAttributes): Int {
        val mils = attrs.mediaSize?.heightMils ?: 11690 // A4
        return (mils * 72 / 1000).coerceAtLeast(1)
    }

    /**
     * Print adapter that lays out pre-rendered page [bitmaps], one per PDF
     * page, scaled to fit. Use with [print] for the system dialog, or
     * [writeTo] for silent save-to-file. Caller owns the bitmaps.
     */
    class BitmapPagesAdapter(
        private val jobName: String,
        private val bitmaps: List<Bitmap>
    ) : PrintDocumentAdapter() {

        private var attributes: PrintAttributes = a4Attributes()

        override fun onLayout(
            oldAttributes: PrintAttributes?,
            newAttributes: PrintAttributes,
            cancellationSignal: CancellationSignal?,
            callback: LayoutResultCallback,
            extras: Bundle?
        ) {
            attributes = newAttributes
            val info = PrintDocumentInfo.Builder(jobName)
                .setContentType(PrintDocumentInfo.CONTENT_TYPE_DOCUMENT)
                .setPageCount(bitmaps.size)
                .build()
            callback.onLayoutFinished(info, oldAttributes != newAttributes)
        }

        override fun onWrite(
            pages: Array<out PageRange>,
            destination: ParcelFileDescriptor,
            cancellationSignal: CancellationSignal?,
            callback: WriteResultCallback
        ) {
            try {
                FileOutputStream(destination.fileDescriptor).use { out ->
                    writeBitmapsToStream(bitmaps, out, attributes) {
                        cancellationSignal?.isCanceled == true
                    }
                }
                callback.onWriteFinished(arrayOf(PageRange.ALL_PAGES))
            } catch (e: InterruptedException) {
                callback.onWriteCancelled()
            } catch (e: Exception) {
                callback.onWriteFailed(e.message)
            }
        }

        /** Save these pages as a PDF [file] without the print dialog. */
        fun writeTo(file: File): Boolean =
            writeBitmapsToPdf(bitmaps, file, attributes)
    }
}

/**
 * Minimal PDF viewer core over [PdfRenderer]: open a file, count pages,
 * render a page to a Bitmap. Not thread-safe (PdfRenderer allows one open
 * page at a time) — call from one thread or synchronise externally;
 * rendering is heavy, keep it off the main thread. Call [close] when done.
 */
class PdfViewer private constructor(
    private val descriptor: ParcelFileDescriptor,
    private val renderer: PdfRenderer
) : AutoCloseable {

    companion object {
        /** Open a PDF [file] for viewing. Throws on unreadable/corrupt files. */
        fun open(file: File): PdfViewer {
            val descriptor = ParcelFileDescriptor.open(
                file, ParcelFileDescriptor.MODE_READ_ONLY
            )
            return try {
                PdfViewer(descriptor, PdfRenderer(descriptor))
            } catch (e: Exception) {
                descriptor.close()
                throw e
            }
        }

        /** Open a PDF from an already-open read [descriptor] (takes ownership). */
        fun open(descriptor: ParcelFileDescriptor): PdfViewer =
            PdfViewer(descriptor, PdfRenderer(descriptor))
    }

    /** Number of pages in the document. */
    val pageCount: Int get() = renderer.pageCount

    /**
     * Render page [index] (0-based) to a Bitmap [targetWidthPx] wide,
     * keeping the page aspect ratio, on a white background.
     */
    fun renderPage(index: Int, targetWidthPx: Int): Bitmap {
        require(index in 0 until renderer.pageCount) { "page out of range: $index" }
        require(targetWidthPx > 0) { "targetWidthPx must be positive" }
        renderer.openPage(index).use { page ->
            val scale = targetWidthPx.toFloat() / page.width
            val heightPx = (page.height * scale).toInt().coerceAtLeast(1)
            val bitmap = Bitmap.createBitmap(
                targetWidthPx, heightPx, Bitmap.Config.ARGB_8888
            )
            bitmap.eraseColor(Color.WHITE)
            val matrix = Matrix().apply { setScale(scale, scale) }
            page.render(bitmap, null, matrix, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
            return bitmap
        }
    }

    /** Page size in PDF points as (width, height), without rendering. */
    fun pageSize(index: Int): Pair<Int, Int> {
        require(index in 0 until renderer.pageCount) { "page out of range: $index" }
        renderer.openPage(index).use { page ->
            return page.width to page.height
        }
    }

    override fun close() {
        try {
            renderer.close()
        } finally {
            descriptor.close()
        }
    }
}
