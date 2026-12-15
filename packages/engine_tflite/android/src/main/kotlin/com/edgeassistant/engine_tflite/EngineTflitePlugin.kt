package com.edgeassistant.engine_tflite

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result
import org.tensorflow.lite.DataType
import org.tensorflow.lite.Interpreter
import java.io.File
import java.io.FileInputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.channels.FileChannel
import java.util.concurrent.Executors
import java.util.zip.ZipFile
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min

/**
 * Flutter Android plugin executing TensorFlow Lite image classification
 * off the main UI isolate using `org.tensorflow:tensorflow-lite`.
 */
class EngineTflitePlugin : FlutterPlugin, MethodCallHandler {

    companion object {
        const val METHOD_CHANNEL = "com.edgeassistant.engine_tflite/methods"

        /** Number of ranked labels returned: the top result plus runners-up. */
        private const val TOP_K = 3
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val workerExecutor = Executors.newSingleThreadExecutor()

    private var methodChannel: MethodChannel? = null
    private var interpreter: Interpreter? = null
    private var loadedModelPath: String? = null
    private var labels: List<String> = emptyList()

    private var inputWidth = 224
    private var inputHeight = 224
    private var inputType: DataType = DataType.UINT8
    private var outputClasses = 1000
    private var outputType: DataType = DataType.UINT8
    private var outputScale = 0.0f
    private var outputZeroPoint = 0

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        methodChannel = MethodChannel(binding.binaryMessenger, METHOD_CHANNEL).apply {
            setMethodCallHandler(this@EngineTflitePlugin)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        methodChannel?.setMethodCallHandler(null)
        methodChannel = null
        workerExecutor.execute {
            releaseInternal()
        }
        workerExecutor.shutdown()
    }

    override fun onMethodCall(call: MethodCall, result: Result) {
        when (call.method) {
            "initModel" -> {
                val modelPath = call.argument<String>("modelPath")
                if (modelPath.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "modelPath is required.", null)
                    return
                }
                val labelsPath = call.argument<String>("labelsPath")
                val numThreads = call.argument<Int>("numThreads") ?: 2
                initModel(modelPath, labelsPath, numThreads, result)
            }
            "classify" -> {
                val bytes = call.argument<ByteArray>("bytes")
                if (bytes == null || bytes.isEmpty()) {
                    result.error("INVALID_ARGS", "bytes is required.", null)
                    return
                }
                val modelName = call.argument<String>("modelName")
                classify(bytes, modelName, result)
            }
            "dispose" -> {
                workerExecutor.execute {
                    releaseInternal()
                    mainHandler.post { result.success(null) }
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun initModel(
        modelPath: String,
        labelsPath: String?,
        numThreads: Int,
        result: Result,
    ) {
        workerExecutor.execute {
            try {
                if (interpreter != null && loadedModelPath == modelPath) {
                    mainHandler.post {
                        result.success(
                            hashMapOf(
                                "inputWidth" to inputWidth,
                                "inputHeight" to inputHeight,
                                "numClasses" to outputClasses,
                                "labelsCount" to labels.size,
                            ),
                        )
                    }
                    return@execute
                }

                val modelFile = File(modelPath)
                if (!modelFile.exists() || !modelFile.isFile || modelFile.length() <= 0L) {
                    mainHandler.post {
                        result.error(
                            "MODEL_NOT_FOUND",
                            "Modèle TFLite introuvable : $modelPath",
                            null,
                        )
                    }
                    return@execute
                }

                releaseInternal()

                val mappedBuffer = FileInputStream(modelFile).use { stream ->
                    stream.channel.map(FileChannel.MapMode.READ_ONLY, 0L, modelFile.length())
                }
                val options = Interpreter.Options().setNumThreads(numThreads.coerceIn(1, 4))
                val loadedInterpreter = Interpreter(mappedBuffer, options)

                val inTensor = loadedInterpreter.getInputTensor(0)
                val inShape = inTensor.shape()
                if (inShape.size >= 4) {
                    inputHeight = inShape[1]
                    inputWidth = inShape[2]
                }
                inputType = inTensor.dataType()

                val outTensor = loadedInterpreter.getOutputTensor(0)
                val outShape = outTensor.shape()
                outputClasses = if (outShape.isNotEmpty()) outShape.last() else 1000
                outputType = outTensor.dataType()
                val quantParams = outTensor.quantizationParams()
                outputScale = quantParams.scale
                outputZeroPoint = quantParams.zeroPoint

                labels = loadLabels(modelFile, labelsPath)
                interpreter = loadedInterpreter
                loadedModelPath = modelPath

                mainHandler.post {
                    result.success(
                        hashMapOf(
                            "inputWidth" to inputWidth,
                            "inputHeight" to inputHeight,
                            "numClasses" to outputClasses,
                            "labelsCount" to labels.size,
                        ),
                    )
                }
            } catch (e: Exception) {
                releaseInternal()
                mainHandler.post {
                    result.error(
                        "MODEL_LOAD_FAILED",
                        "Échec du chargement TFLite : ${e.message}",
                        null,
                    )
                }
            }
        }
    }

    private fun classify(bytes: ByteArray, modelName: String?, result: Result) {
        workerExecutor.execute {
            val activeInterpreter = interpreter
            if (activeInterpreter == null) {
                mainHandler.post {
                    result.error(
                        "MODEL_NOT_FOUND",
                        "Modèle TFLite non initialisé avant classification.",
                        null,
                    )
                }
                return@execute
            }

            var decodedBitmap: Bitmap? = null
            var croppedBitmap: Bitmap? = null
            var scaledBitmap: Bitmap? = null
            try {
                decodedBitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
                if (decodedBitmap == null) {
                    mainHandler.post {
                        result.error(
                            "INVALID_IMAGE",
                            "Impossible de décoder les octets image.",
                            null,
                        )
                    }
                    return@execute
                }

                // EfficientNet was trained on centre crops: squashing a 4:3 photo
                // into 224x224 distorts shapes and lowers the top-1 accuracy.
                croppedBitmap = centerSquare(decodedBitmap)
                scaledBitmap = if (
                    croppedBitmap.width == inputWidth && croppedBitmap.height == inputHeight
                ) {
                    croppedBitmap
                } else {
                    Bitmap.createScaledBitmap(croppedBitmap, inputWidth, inputHeight, true)
                }

                val pixelCount = inputWidth * inputHeight
                val pixels = IntArray(pixelCount)
                scaledBitmap.getPixels(pixels, 0, inputWidth, 0, 0, inputWidth, inputHeight)

                val inputBuffer = packInputBuffer(pixels)
                val startMs = SystemClock.elapsedRealtime()
                val scores = runInference(activeInterpreter, inputBuffer)
                val latencyMs = max(0L, SystemClock.elapsedRealtime() - startMs).toInt()

                val probs = ensureProbabilities(scores)
                val ranked = probs.indices
                    .sortedByDescending { probs[it] }
                    .take(TOP_K)
                val bestIndex = ranked.firstOrNull() ?: 0
                val resolvedLabel = displayLabel(bestIndex)
                val clampedConfidence = clampProbability(probs.getOrElse(bestIndex) { 0f })
                val alternatives = ranked.drop(1).map { index ->
                    hashMapOf<String, Any>(
                        "label" to displayLabel(index),
                        "confidence" to clampProbability(probs[index]),
                    )
                }

                mainHandler.post {
                    result.success(
                        hashMapOf(
                            "label" to resolvedLabel,
                            "confidence" to clampedConfidence,
                            "alternatives" to alternatives,
                            "latencyMs" to latencyMs,
                            "modelName" to (modelName?.takeIf { it.isNotBlank() } ?: "EfficientNet-Lite0-int8"),
                        ),
                    )
                }
            } catch (e: Exception) {
                mainHandler.post {
                    result.error(
                        "CLASSIFY_FAILED",
                        "Échec de classification TFLite : ${e.message}",
                        null,
                    )
                }
            } finally {
                if (scaledBitmap != null && scaledBitmap !== croppedBitmap && !scaledBitmap.isRecycled) {
                    scaledBitmap.recycle()
                }
                if (croppedBitmap != null && croppedBitmap !== decodedBitmap && !croppedBitmap.isRecycled) {
                    croppedBitmap.recycle()
                }
                if (decodedBitmap != null && !decodedBitmap.isRecycled) {
                    decodedBitmap.recycle()
                }
            }
        }
    }

    /** Returns the largest centred square of [bitmap], or [bitmap] itself. */
    private fun centerSquare(bitmap: Bitmap): Bitmap {
        val side = min(bitmap.width, bitmap.height)
        if (bitmap.width == bitmap.height) return bitmap
        val left = (bitmap.width - side) / 2
        val top = (bitmap.height - side) / 2
        return Bitmap.createBitmap(bitmap, left, top, side, side)
    }

    /**
     * Turns a raw ImageNet entry such as "golden_retriever" or
     * "tabby, tabby cat" into "golden retriever" / "tabby".
     */
    private fun displayLabel(index: Int): String {
        val raw = labels.getOrNull(index)?.trim().orEmpty()
        val cleaned = raw.substringBefore(',').replace('_', ' ').trim()
        return cleaned.ifEmpty { "classe_$index" }
    }

    private fun clampProbability(value: Float): Double =
        min(1.0, max(0.0, value.toDouble()))

    private fun packInputBuffer(pixels: IntArray): ByteBuffer {
        val channelSize = pixels.size * 3
        val bytesPerValue = if (inputType == DataType.FLOAT32) 4 else 1
        val buffer = ByteBuffer.allocateDirect(channelSize * bytesPerValue)
            .order(ByteOrder.nativeOrder())

        when (inputType) {
            DataType.FLOAT32 -> {
                for (px in pixels) {
                    val r = ((px shr 16) and 0xFF).toFloat()
                    val g = ((px shr 8) and 0xFF).toFloat()
                    val b = (px and 0xFF).toFloat()
                    buffer.putFloat((r - 127.5f) / 127.5f)
                    buffer.putFloat((g - 127.5f) / 127.5f)
                    buffer.putFloat((b - 127.5f) / 127.5f)
                }
            }
            DataType.INT8 -> {
                for (px in pixels) {
                    val r = ((px shr 16) and 0xFF) - 128
                    val g = ((px shr 8) and 0xFF) - 128
                    val b = (px and 0xFF) - 128
                    buffer.put(r.toByte())
                    buffer.put(g.toByte())
                    buffer.put(b.toByte())
                }
            }
            else -> {
                for (px in pixels) {
                    buffer.put(((px shr 16) and 0xFF).toByte())
                    buffer.put(((px shr 8) and 0xFF).toByte())
                    buffer.put((px and 0xFF).toByte())
                }
            }
        }
        buffer.rewind()
        return buffer
    }

    private fun runInference(activeInterpreter: Interpreter, inputBuffer: ByteBuffer): FloatArray {
        val scores = FloatArray(outputClasses)
        when (outputType) {
            DataType.UINT8 -> {
                val outBytes = Array(1) { ByteArray(outputClasses) }
                activeInterpreter.run(inputBuffer, outBytes)
                val row = outBytes[0]
                for (i in 0 until outputClasses) {
                    val raw = row[i].toInt() and 0xFF
                    scores[i] = if (outputScale > 0.0f) {
                        (raw - outputZeroPoint) * outputScale
                    } else {
                        raw / 255.0f
                    }
                }
            }
            DataType.INT8 -> {
                val outBytes = Array(1) { ByteArray(outputClasses) }
                activeInterpreter.run(inputBuffer, outBytes)
                val row = outBytes[0]
                for (i in 0 until outputClasses) {
                    val raw = row[i].toInt()
                    scores[i] = if (outputScale > 0.0f) {
                        (raw - outputZeroPoint) * outputScale
                    } else {
                        raw / 127.0f
                    }
                }
            }
            else -> {
                val outFloats = Array(1) { FloatArray(outputClasses) }
                activeInterpreter.run(inputBuffer, outFloats)
                System.arraycopy(outFloats[0], 0, scores, 0, outputClasses)
            }
        }
        return scores
    }

    private fun ensureProbabilities(scores: FloatArray): FloatArray {
        if (scores.isEmpty()) return scores
        var minVal = Float.MAX_VALUE
        var maxVal = -Float.MAX_VALUE
        var sumVal = 0.0f
        for (value in scores) {
            if (value < minVal) minVal = value
            if (value > maxVal) maxVal = value
            sumVal += value
        }

        // Les modèles MediaPipe intègrent déjà une couche Softmax (la version uint8
        // peut totaliser ~0.85..1.0 à cause de l'arrondi 1/256).
        if (minVal >= 0.0f && maxVal <= 1.0001f && sumVal in 0.5f..1.05f) {
            return scores
        }

        val probs = FloatArray(scores.size)
        var expSum = 0.0
        for (i in scores.indices) {
            val e = exp((scores[i] - maxVal).toDouble()).toFloat()
            probs[i] = e
            expSum += e
        }
        if (expSum > 0.0) {
            for (i in probs.indices) {
                probs[i] = (probs[i] / expSum).toFloat()
            }
        }
        return probs
    }

    private fun loadLabels(modelFile: File, labelsPath: String?): List<String> {
        if (!labelsPath.isNullOrBlank()) {
            val externalFile = File(labelsPath)
            if (externalFile.exists() && externalFile.isFile) {
                val parsed = externalFile.readLines(Charsets.UTF_8)
                    .map { it.trim() }
                    .filter { it.isNotEmpty() }
                if (parsed.isNotEmpty()) {
                    return parsed
                }
            }
        }

        return try {
            ZipFile(modelFile).use { zip ->
                val entries = zip.entries()
                while (entries.hasMoreElements()) {
                    val entry = entries.nextElement()
                    val lower = entry.name.lowercase()
                    if (!entry.isDirectory && lower.endsWith(".txt") && lower.contains("label")) {
                        val content = zip.getInputStream(entry).bufferedReader(Charsets.UTF_8).use {
                            it.readLines()
                        }
                        val parsed = content.map { it.trim() }.filter { it.isNotEmpty() }
                        if (parsed.isNotEmpty()) {
                            return parsed
                        }
                    }
                }
                emptyList()
            }
        } catch (_: Exception) {
            emptyList()
        }
    }

    private fun releaseInternal() {
        try {
            interpreter?.close()
        } catch (_: Exception) {
            // Best-effort interpreter disposal.
        }
        interpreter = null
        loadedModelPath = null
        labels = emptyList()
    }
}
