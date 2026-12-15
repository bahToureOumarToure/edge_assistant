package com.edgeassistant.edge_assistant

import android.app.Activity
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * Lightweight Android camera & gallery bridge for Vision image acquisition.
 *
 * Uses system intents (`ACTION_IMAGE_CAPTURE` / `ACTION_GET_CONTENT`) so no
 * extra storage or camera runtime permissions are required on Android 13+.
 * Bitmap decoding & JPEG downscaling execute off the UI thread.
 */
class VisionImageBridge(
    private val activity: Activity,
    messenger: BinaryMessenger,
) : MethodCallHandler {

    companion object {
        const val CHANNEL_NAME = "com.edgeassistant.edge_assistant/vision_image"
        private const val REQUEST_CAMERA = 42011
        private const val REQUEST_GALLERY = 42012
        private const val MAX_DIMENSION = 640
        private const val JPEG_QUALITY = 85
    }

    private val channel = MethodChannel(messenger, CHANNEL_NAME).apply {
        setMethodCallHandler(this@VisionImageBridge)
    }
    private val mainHandler = Handler(Looper.getMainLooper())
    private val workerExecutor = Executors.newSingleThreadExecutor()
    private var pendingResult: Result? = null

    override fun onMethodCall(call: MethodCall, result: Result) {
        when (call.method) {
            "pickImage" -> {
                val source = call.argument<String>("source") ?: "camera"
                launchPicker(source, result)
            }
            else -> result.notImplemented()
        }
    }

    private fun launchPicker(source: String, result: Result) {
        if (pendingResult != null) {
            result.error("PICKER_BUSY", "Sélection d'image déjà en cours.", null)
            return
        }

        val intent: Intent
        val requestCode: Int
        if (source == "gallery") {
            intent = Intent(Intent.ACTION_GET_CONTENT).apply {
                type = "image/*"
                addCategory(Intent.CATEGORY_OPENABLE)
            }
            requestCode = REQUEST_GALLERY
        } else {
            intent = Intent(MediaStore.ACTION_IMAGE_CAPTURE)
            requestCode = REQUEST_CAMERA
        }

        try {
            pendingResult = result
            @Suppress("DEPRECATION")
            activity.startActivityForResult(intent, requestCode)
        } catch (e: Exception) {
            pendingResult = null
            result.error(
                "PICKER_UNAVAILABLE",
                "Impossible d'ouvrir l'appareil photo ou la galerie : ${e.message}",
                null,
            )
        }
    }

    fun handleActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST_CAMERA && requestCode != REQUEST_GALLERY) {
            return false
        }
        val callback = pendingResult ?: return true
        pendingResult = null

        if (resultCode != Activity.RESULT_OK || data == null) {
            callback.success(null)
            return true
        }

        if (requestCode == REQUEST_CAMERA) {
            val bitmap = extractThumbnailBitmap(data)
            if (bitmap != null) {
                workerExecutor.execute {
                    encodeAndReply(bitmap, callback)
                }
                return true
            }
            val cameraUri = data.data
            if (cameraUri == null) {
                callback.error("NO_IMAGE", "Aucune image retournée par l'appareil photo.", null)
                return true
            }
            workerExecutor.execute {
                try {
                    val decoded = decodeDownscaledUri(cameraUri)
                    if (decoded == null) {
                        mainHandler.post {
                            callback.error(
                                "NO_IMAGE",
                                "Aucune image retournée par l'appareil photo.",
                                null,
                            )
                        }
                        return@execute
                    }
                    encodeAndReply(decoded, callback)
                } catch (e: Exception) {
                    mainHandler.post {
                        callback.error(
                            "READ_FAILED",
                            "Lecture de l'image caméra impossible : ${e.message}",
                            null,
                        )
                    }
                }
            }
            return true
        }

        val uri: Uri? = data.data
        if (uri == null) {
            callback.success(null)
            return true
        }

        workerExecutor.execute {
            try {
                val bitmap = decodeDownscaledUri(uri)
                if (bitmap == null) {
                    mainHandler.post {
                        callback.error("DECODE_FAILED", "Format d'image non pris en charge.", null)
                    }
                    return@execute
                }
                encodeAndReply(bitmap, callback)
            } catch (e: Exception) {
                mainHandler.post {
                    callback.error(
                        "READ_FAILED",
                        "Lecture de l'image impossible : ${e.message}",
                        null,
                    )
                }
            }
        }
        return true
    }

    private fun extractThumbnailBitmap(data: Intent): Bitmap? {
        val extras = data.extras ?: return null
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            extras.getParcelable("data", Bitmap::class.java)
        } else {
            @Suppress("DEPRECATION")
            extras.get("data") as? Bitmap
        }
    }

    private fun decodeDownscaledUri(uri: Uri): Bitmap? {
        val resolver = activity.applicationContext.contentResolver
        val boundsOpts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        resolver.openInputStream(uri)?.use { stream ->
            BitmapFactory.decodeStream(stream, null, boundsOpts)
        }
        val srcWidth = boundsOpts.outWidth
        val srcHeight = boundsOpts.outHeight
        if (srcWidth <= 0 || srcHeight <= 0) {
            return null
        }

        var sampleSize = 1
        while (srcWidth / (sampleSize * 2) >= MAX_DIMENSION ||
            srcHeight / (sampleSize * 2) >= MAX_DIMENSION
        ) {
            sampleSize *= 2
        }

        val decodeOpts = BitmapFactory.Options().apply { inSampleSize = sampleSize }
        val decoded = resolver.openInputStream(uri)?.use { stream ->
            BitmapFactory.decodeStream(stream, null, decodeOpts)
        } ?: return null
        return applyExifOrientation(decoded, readExifOrientation(uri))
    }

    /**
     * Reads the EXIF orientation of [uri], or [ExifInterface.ORIENTATION_NORMAL].
     *
     * Most phone cameras store pixels in sensor orientation and only flag the
     * rotation in EXIF: without this step a portrait photo reaches the
     * classifier lying on its side.
     */
    private fun readExifOrientation(uri: Uri): Int = try {
        activity.applicationContext.contentResolver.openInputStream(uri)?.use { stream ->
            ExifInterface(stream).getAttributeInt(
                ExifInterface.TAG_ORIENTATION,
                ExifInterface.ORIENTATION_NORMAL,
            )
        } ?: ExifInterface.ORIENTATION_NORMAL
    } catch (_: Exception) {
        ExifInterface.ORIENTATION_NORMAL
    }

    /** Returns [bitmap] rotated or mirrored upright, recycling the source. */
    private fun applyExifOrientation(bitmap: Bitmap, orientation: Int): Bitmap {
        val matrix = Matrix()
        when (orientation) {
            ExifInterface.ORIENTATION_ROTATE_90 -> matrix.postRotate(90f)
            ExifInterface.ORIENTATION_ROTATE_180 -> matrix.postRotate(180f)
            ExifInterface.ORIENTATION_ROTATE_270 -> matrix.postRotate(270f)
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.preScale(-1f, 1f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> matrix.preScale(1f, -1f)
            ExifInterface.ORIENTATION_TRANSPOSE -> {
                matrix.postRotate(90f)
                matrix.preScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_TRANSVERSE -> {
                matrix.postRotate(270f)
                matrix.preScale(-1f, 1f)
            }
            else -> return bitmap
        }
        val upright = Bitmap.createBitmap(
            bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true,
        )
        if (upright !== bitmap) bitmap.recycle()
        return upright
    }

    private fun encodeAndReply(rawBitmap: Bitmap, callback: Result) {
        try {
            val scaled = scaleIfNeeded(rawBitmap)
            val stream = ByteArrayOutputStream()
            scaled.compress(Bitmap.CompressFormat.JPEG, JPEG_QUALITY, stream)
            val jpegBytes = stream.toByteArray()
            val payload = hashMapOf<String, Any>(
                "bytes" to jpegBytes,
                "width" to scaled.width,
                "height" to scaled.height,
            )
            if (scaled !== rawBitmap) {
                scaled.recycle()
            }
            mainHandler.post { callback.success(payload) }
        } catch (e: Exception) {
            mainHandler.post {
                callback.error("ENCODE_FAILED", "Compression JPEG échouée : ${e.message}", null)
            }
        }
    }

    private fun scaleIfNeeded(bitmap: Bitmap): Bitmap {
        val maxSide = max(bitmap.width, bitmap.height)
        if (maxSide <= MAX_DIMENSION) return bitmap
        val ratio = MAX_DIMENSION.toFloat() / maxSide.toFloat()
        val targetW = max(1, (bitmap.width * ratio).roundToInt())
        val targetH = max(1, (bitmap.height * ratio).roundToInt())
        return Bitmap.createScaledBitmap(bitmap, targetW, targetH, true)
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        pendingResult = null
        workerExecutor.shutdown()
    }
}
