package com.ahmed.netline.v11

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.os.Bundle
import android.view.Gravity
import android.widget.Button
import android.widget.FrameLayout
import android.widget.TextView
import androidx.activity.ComponentActivity
import androidx.camera.core.Camera
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Full-screen QR scanner: CameraX preview + ZXing analysis (see [QrDecode]).
 *
 * Launch with [createIntent] via startActivityForResult / ActivityResult API.
 * On success: RESULT_OK with the decoded text in [EXTRA_RESULT].
 * On denial/failure: RESULT_CANCELED with a reason in [EXTRA_ERROR]
 * ("permission_denied" or "camera_error").
 *
 * Requires CameraX 1.7.0 (camera-core, camera-camera2, camera-lifecycle,
 * camera-view) + ZXing core 3.5.4. CAMERA permission is already declared in
 * the manifest; this activity requests it at runtime.
 * Manifest entry needed (exported=false, portrait):
 *   <activity android:name=".v11.QrScanActivity" android:exported="false"
 *       android:screenOrientation="portrait"
 *       android:theme="@android:style/Theme.Material.NoActionBar"/>
 */
class QrScanActivity : ComponentActivity() {

    companion object {
        /** Result extra: decoded QR text (String), present on RESULT_OK. */
        const val EXTRA_RESULT = "com.ahmed.netline.v11.QR_RESULT"

        /** Result extra: failure reason (String), present on RESULT_CANCELED. */
        const val EXTRA_ERROR = "com.ahmed.netline.v11.QR_ERROR"

        private const val REQUEST_CAMERA = 0x5152 // "QR"

        /** Intent to launch the scanner from any context. */
        fun createIntent(context: Context): Intent =
            Intent(context, QrScanActivity::class.java)
    }

    private lateinit var previewView: PreviewView
    private lateinit var torchButton: Button
    private var camera: Camera? = null
    private var torchOn = false
    private val analysisExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    private val finished = AtomicBoolean(false)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(buildLayout())
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA)
            == PackageManager.PERMISSION_GRANTED
        ) {
            startCamera()
        } else {
            ActivityCompat.requestPermissions(
                this, arrayOf(Manifest.permission.CAMERA), REQUEST_CAMERA
            )
        }
    }

    /** Preview + hint label + torch toggle, built in code (no layout XML). */
    private fun buildLayout(): FrameLayout {
        previewView = PreviewView(this).apply {
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT
            )
            scaleType = PreviewView.ScaleType.FILL_CENTER
        }
        val hint = TextView(this).apply {
            text = "Point the camera at a QR code"
            setTextColor(Color.WHITE)
            setBackgroundColor(0x66000000)
            setPadding(32, 16, 32, 16)
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.WRAP_CONTENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.TOP or Gravity.CENTER_HORIZONTAL
            ).apply { topMargin = 48 }
        }
        torchButton = Button(this).apply {
            text = "Torch"
            visibility = android.view.View.GONE
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.WRAP_CONTENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL
            ).apply { bottomMargin = 64 }
            setOnClickListener { toggleTorch() }
        }
        return FrameLayout(this).apply {
            setBackgroundColor(Color.BLACK)
            addView(previewView)
            addView(hint)
            addView(torchButton)
        }
    }

    @Suppress("DEPRECATION") // simple one-permission flow; result API optional
    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != REQUEST_CAMERA) return
        if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) {
            startCamera()
        } else {
            finishWithError("permission_denied")
        }
    }

    /** Bind preview + analysis use cases to this activity's lifecycle. */
    private fun startCamera() {
        val providerFuture = ProcessCameraProvider.getInstance(this)
        providerFuture.addListener({
            try {
                val provider = providerFuture.get()
                val preview = Preview.Builder().build().also {
                    it.surfaceProvider = previewView.surfaceProvider
                }
                val analysis = ImageAnalysis.Builder()
                    .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
                    .setOutputImageFormat(ImageAnalysis.OUTPUT_IMAGE_FORMAT_YUV_420_888)
                    .build()
                analysis.setAnalyzer(analysisExecutor) { image ->
                    try {
                        if (!finished.get()) {
                            QrDecode.decodeImageProxy(image)?.let { text ->
                                runOnUiThread { finishWithResult(text) }
                            }
                        }
                    } finally {
                        image.close()
                    }
                }
                provider.unbindAll()
                camera = provider.bindToLifecycle(
                    this, CameraSelector.DEFAULT_BACK_CAMERA, preview, analysis
                )
                if (camera?.cameraInfo?.hasFlashUnit() == true) {
                    torchButton.visibility = android.view.View.VISIBLE
                }
            } catch (e: Exception) {
                finishWithError("camera_error")
            }
        }, ContextCompat.getMainExecutor(this))
    }

    /** Toggle the flashlight, when the device has one. */
    private fun toggleTorch() {
        val cam = camera ?: return
        if (!cam.cameraInfo.hasFlashUnit()) return
        torchOn = !torchOn
        cam.cameraControl.enableTorch(torchOn)
    }

    /** Deliver the decoded text and close (exactly once). */
    private fun finishWithResult(text: String) {
        if (!finished.compareAndSet(false, true)) return
        setResult(RESULT_OK, Intent().putExtra(EXTRA_RESULT, text))
        finish()
    }

    /** Deliver a failure reason and close (exactly once). */
    private fun finishWithError(reason: String) {
        if (!finished.compareAndSet(false, true)) return
        setResult(RESULT_CANCELED, Intent().putExtra(EXTRA_ERROR, reason))
        finish()
    }

    override fun onDestroy() {
        super.onDestroy()
        analysisExecutor.shutdown()
    }
}
