package com.edgeassistant.engine_vosk

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.media.audiofx.AutomaticGainControl
import android.media.audiofx.NoiseSuppressor
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result
import io.flutter.plugin.common.PluginRegistry
import org.json.JSONObject
import org.vosk.Model
import org.vosk.Recognizer
import java.io.File
import java.util.concurrent.ConcurrentLinkedQueue
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.sqrt

/**
 * Custom Flutter Android plugin wrapping `com.alphacephei:vosk-android:0.3.75`
 * without blocking the main UI thread.
 *
 * Uses direct `AudioRecord` with `AudioSource.MIC` + hardware AGC/NS +
 * software RMS gain normalization, utterance pause accumulation, and a shared
 * continuous wake-word monitoring mode.
 */
class EngineVoskPlugin :
    FlutterPlugin,
    MethodCallHandler,
    ActivityAware,
    PluginRegistry.RequestPermissionsResultListener {

    companion object {
        const val METHOD_CHANNEL = "com.edgeassistant.engine_vosk/methods"
        const val EVENT_CHANNEL = "com.edgeassistant.engine_vosk/transcripts"
        const val WAKE_WORD_EVENT_CHANNEL = "com.edgeassistant.engine_vosk/wake_word"
        private const val REQUEST_RECORD_AUDIO = 41023

        private const val COMMAND_INITIAL_SILENCE_MS = 8000L
        private const val COMMAND_TRAILING_SILENCE_MS = 1350L
        private const val COMMAND_MAX_DURATION_MS = 18000L
        private const val TARGET_RMS = 3500.0
        private const val MIN_SPEECH_RMS = 110.0
        private const val MAX_SOFTWARE_GAIN = 2.6f

        // Wake word -> command hand-over: how long the microphone stays open
        // after a wake-triggered stop, and how much audio it may buffer.
        private const val WAKE_HANDOFF_LINGER_MS = 2000L
        private const val WAKE_HANDOFF_MAX_CHUNKS = 40
    }

    /** Live wake-word capture handed over to a command capture. */
    private class WakeHandOff(
        val recorder: AudioRecord,
        val agc: AutomaticGainControl?,
        val noiseSuppressor: NoiseSuppressor?,
        val chunkShorts: Int,
        val preroll: List<ShortArray>,
    )

    private enum class CaptureMode {
        COMMAND,
        WAKE_WORD,
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val workerExecutor = Executors.newSingleThreadExecutor()

    private lateinit var applicationContext: Context
    private var methodChannel: MethodChannel? = null
    private var eventChannel: EventChannel? = null
    private var wakeWordEventChannel: EventChannel? = null
    private var eventSink: EventChannel.EventSink? = null
    private var wakeWordEventSink: EventChannel.EventSink? = null

    private var activity: Activity? = null
    private var activityBinding: ActivityPluginBinding? = null

    private var voskModel: Model? = null
    private var loadedModelPath: String? = null

    private var activeStopFlag: AtomicBoolean? = null
    private var activeRecorder: AudioRecord? = null
    private var activeCaptureThread: Thread? = null
    private var activeMode: CaptureMode? = null
    private var activeAgc: AutomaticGainControl? = null
    private var activeNoiseSuppressor: NoiseSuppressor? = null
    private var activeChunkShorts: Int = 0
    private var activeSampleRate: Float = 16000.0f
    private var activeLingerFlag: AtomicBoolean? = null
    private var activeHandOffFlag: AtomicBoolean? = null
    private var activeLingerQueue: ConcurrentLinkedQueue<ShortArray>? = null
    private var lingerGeneration: Long = 0L

    private var pendingPermissionResult: Result? = null
    private var pendingSampleRate: Float = 16000.0f
    private var pendingCaptureMode: CaptureMode = CaptureMode.COMMAND

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        applicationContext = binding.applicationContext
        methodChannel = MethodChannel(binding.binaryMessenger, METHOD_CHANNEL).apply {
            setMethodCallHandler(this@EngineVoskPlugin)
        }
        eventChannel = EventChannel(binding.binaryMessenger, EVENT_CHANNEL).apply {
            setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    eventSink = null
                }
            })
        }
        wakeWordEventChannel = EventChannel(binding.binaryMessenger, WAKE_WORD_EVENT_CHANNEL).apply {
            setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    wakeWordEventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    wakeWordEventSink = null
                }
            })
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        methodChannel?.setMethodCallHandler(null)
        methodChannel = null
        eventChannel?.setStreamHandler(null)
        eventChannel = null
        wakeWordEventChannel?.setStreamHandler(null)
        wakeWordEventChannel = null
        workerExecutor.execute {
            releaseResourcesInternal()
        }
        workerExecutor.shutdown()
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        attachActivity(binding)
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        attachActivity(binding)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        detachActivity()
    }

    override fun onDetachedFromActivity() {
        detachActivity()
    }

    private fun attachActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
        activityBinding = binding
        binding.addRequestPermissionsResultListener(this)
    }

    private fun detachActivity() {
        activityBinding?.removeRequestPermissionsResultListener(this)
        activityBinding = null
        activity = null
    }

    override fun onMethodCall(call: MethodCall, result: Result) {
        when (call.method) {
            "initModel" -> {
                val modelPath = call.argument<String>("modelPath")
                if (modelPath.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "modelPath is required.", null)
                    return
                }
                initModel(modelPath, result)
            }
            "startListening" -> {
                val rate = (call.argument<Number>("sampleRate")?.toFloat()) ?: 16000.0f
                startCaptureWithPermissionCheck(rate, CaptureMode.COMMAND, result)
            }
            "stopListening" -> {
                stopCapture(modeFilter = null, result = result)
            }
            "startWakeWord" -> {
                val rate = (call.argument<Number>("sampleRate")?.toFloat()) ?: 16000.0f
                startCaptureWithPermissionCheck(rate, CaptureMode.WAKE_WORD, result)
            }
            "stopWakeWord" -> {
                val keepAudio = call.argument<Boolean>("keepAudioForCommand") ?: false
                if (keepAudio) {
                    lingerWakeCapture(result)
                } else {
                    stopCapture(modeFilter = CaptureMode.WAKE_WORD, result = result)
                }
            }
            "dispose" -> {
                disposeNative(result)
            }
            else -> result.notImplemented()
        }
    }

    private fun initModel(modelPath: String, result: Result) {
        workerExecutor.execute {
            try {
                if (voskModel != null && loadedModelPath == modelPath) {
                    mainHandler.post { result.success(null) }
                    return@execute
                }
                val dir = File(modelPath)
                if (!dir.exists() || !dir.isDirectory || dir.list()?.isEmpty() != false) {
                    mainHandler.post {
                        result.error(
                            "MODEL_NOT_FOUND",
                            "Modèle Vosk introuvable : $modelPath",
                            null,
                        )
                    }
                    return@execute
                }

                stopCaptureInternal()
                voskModel?.close()
                voskModel = Model(modelPath)
                loadedModelPath = modelPath
                mainHandler.post { result.success(null) }
            } catch (e: Exception) {
                mainHandler.post {
                    result.error(
                        "MODEL_LOAD_FAILED",
                        "Échec de chargement du modèle Vosk : ${e.message}",
                        null,
                    )
                }
            }
        }
    }

    private fun startCaptureWithPermissionCheck(
        sampleRate: Float,
        mode: CaptureMode,
        result: Result,
    ) {
        val granted = ContextCompat.checkSelfPermission(
            applicationContext,
            Manifest.permission.RECORD_AUDIO,
        ) == PackageManager.PERMISSION_GRANTED

        if (granted) {
            startCaptureInternal(sampleRate, mode, result)
            return
        }

        val currentActivity = activity
        if (currentActivity == null) {
            result.error(
                "PERMISSION_DENIED",
                "Permission microphone requise mais aucune activité active.",
                null,
            )
            return
        }

        if (pendingPermissionResult != null) {
            result.error(
                "PERMISSION_PENDING",
                "Une demande de permission microphone est déjà en cours.",
                null,
            )
            return
        }

        pendingPermissionResult = result
        pendingSampleRate = sampleRate
        pendingCaptureMode = mode
        ActivityCompat.requestPermissions(
            currentActivity,
            arrayOf(Manifest.permission.RECORD_AUDIO),
            REQUEST_RECORD_AUDIO,
        )
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ): Boolean {
        if (requestCode != REQUEST_RECORD_AUDIO) return false
        val callback = pendingPermissionResult
        pendingPermissionResult = null
        if (callback == null) return true

        val granted = grantResults.isNotEmpty() &&
            grantResults[0] == PackageManager.PERMISSION_GRANTED
        if (!granted) {
            callback.error(
                "PERMISSION_DENIED",
                "Permission microphone refusée par l'utilisateur.",
                null,
            )
            return true
        }
        startCaptureInternal(pendingSampleRate, pendingCaptureMode, callback)
        return true
    }

    @SuppressLint("MissingPermission")
    private fun startCaptureInternal(
        sampleRate: Float,
        mode: CaptureMode,
        result: Result,
    ) {
        workerExecutor.execute {
            try {
                val activeModel = voskModel
                if (activeModel == null) {
                    mainHandler.post {
                        result.error(
                            "MODEL_NOT_FOUND",
                            "Modèle Vosk non initialisé avant écoute.",
                            null,
                        )
                    }
                    return@execute
                }

                val handOff = if (mode == CaptureMode.COMMAND) {
                    takeLingeringWakeCapture(sampleRate)
                } else {
                    null
                }
                if (handOff == null) {
                    stopCaptureInternal()
                }

                val rateHz = sampleRate.toInt().coerceAtLeast(8000)
                val minBufBytes = AudioRecord.getMinBufferSize(
                    rateHz,
                    AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT,
                )
                val chunkShorts = handOff?.chunkShorts ?: maxOf(rateHz / 10, 1600)
                val bufferBytes = maxOf(minBufBytes * 2, chunkShorts * 4)

                val recorder = handOff?.recorder
                    ?: createBestRecorder(rateHz, bufferBytes)
                    ?: throw IllegalStateException("AudioRecord indisponible sur cet appareil.")
                val voskRecognizer = try {
                    Recognizer(activeModel, sampleRate)
                } catch (e: Exception) {
                    handOff?.agc?.runCatching { release() }
                    handOff?.noiseSuppressor?.runCatching { release() }
                    recorder.runCatching {
                        stop()
                        release()
                    }
                    throw e
                }

                val agc = if (handOff != null) handOff.agc else runCatching {
                    if (AutomaticGainControl.isAvailable()) {
                        AutomaticGainControl.create(recorder.audioSessionId)?.apply {
                            enabled = true
                        }
                    } else {
                        null
                    }
                }.getOrNull()

                val noiseSuppressor = if (handOff != null) handOff.noiseSuppressor else runCatching {
                    if (NoiseSuppressor.isAvailable()) {
                        NoiseSuppressor.create(recorder.audioSessionId)?.apply {
                            enabled = true
                        }
                    } else {
                        null
                    }
                }.getOrNull()

                val stopFlag = AtomicBoolean(false)
                val lingerFlag = AtomicBoolean(false)
                val handOffFlag = AtomicBoolean(false)
                val lingerQueue = ConcurrentLinkedQueue<ShortArray>()
                val preroll = handOff?.preroll ?: emptyList()
                val captureThread = Thread(
                    {
                        runCaptureLoop(
                            mode = mode,
                            recorder = recorder,
                            voskRecognizer = voskRecognizer,
                            agc = agc,
                            noiseSuppressor = noiseSuppressor,
                            chunkShorts = chunkShorts,
                            stopFlag = stopFlag,
                            lingerFlag = lingerFlag,
                            handOffFlag = handOffFlag,
                            lingerQueue = lingerQueue,
                            preroll = preroll,
                        )
                    },
                    "vosk-audio-${mode.name.lowercase()}",
                )

                activeStopFlag = stopFlag
                activeRecorder = recorder
                activeCaptureThread = captureThread
                activeMode = mode
                activeAgc = agc
                activeNoiseSuppressor = noiseSuppressor
                activeChunkShorts = chunkShorts
                activeSampleRate = sampleRate
                activeLingerFlag = lingerFlag
                activeHandOffFlag = handOffFlag
                activeLingerQueue = lingerQueue

                if (handOff == null) {
                    recorder.startRecording()
                }
                captureThread.start()
                mainHandler.post { result.success(null) }
            } catch (e: Exception) {
                stopCaptureInternal()
                val errorCode = if (mode == CaptureMode.WAKE_WORD) {
                    "WAKE_WORD_START_FAILED"
                } else {
                    "STT_START_FAILED"
                }
                mainHandler.post {
                    result.error(
                        errorCode,
                        "Impossible de démarrer l'écoute Vosk : ${e.message}",
                        null,
                    )
                }
            }
        }
    }

    @SuppressLint("MissingPermission")
    private fun createBestRecorder(rateHz: Int, bufferBytes: Int): AudioRecord? {
        val sources = intArrayOf(
            MediaRecorder.AudioSource.MIC,
            MediaRecorder.AudioSource.VOICE_RECOGNITION,
        )
        for (source in sources) {
            val candidate = try {
                AudioRecord(
                    source,
                    rateHz,
                    AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT,
                    bufferBytes,
                )
            } catch (_: Exception) {
                null
            }
            if (candidate != null) {
                if (candidate.state == AudioRecord.STATE_INITIALIZED) {
                    return candidate
                }
                candidate.runCatching { release() }
            }
        }
        return null
    }

    private fun runCaptureLoop(
        mode: CaptureMode,
        recorder: AudioRecord,
        voskRecognizer: Recognizer,
        agc: AutomaticGainControl?,
        noiseSuppressor: NoiseSuppressor?,
        chunkShorts: Int,
        stopFlag: AtomicBoolean,
        lingerFlag: AtomicBoolean,
        handOffFlag: AtomicBoolean,
        lingerQueue: ConcurrentLinkedQueue<ShortArray>,
        preroll: List<ShortArray>,
    ) {
        val shortBuffer = ShortArray(chunkShorts)
        // Audio buffered during a wake-word hand-over, already gain-adjusted:
        // fed to the recognizer before any fresh read.
        val pendingPreroll = ArrayDeque(preroll)
        var currentGain = 1.0f

        val accumulated = StringBuilder()
        var lastEmitted = ""
        var lastPartial = ""
        var hasHeardSpeech = false
        val startMs = SystemClock.elapsedRealtime()
        var lastSpeechMs = startMs

        try {
            while (!stopFlag.get()) {
                val buffered = pendingPreroll.removeFirstOrNull()
                val chunk: ShortArray
                val readCount: Int
                if (buffered != null) {
                    chunk = buffered
                    readCount = buffered.size
                } else {
                    readCount = recorder.read(shortBuffer, 0, shortBuffer.size)
                    if (readCount < 0) {
                        break
                    }
                    if (readCount == 0) {
                        continue
                    }
                    currentGain = applySoftwareGain(shortBuffer, readCount, currentGain)
                    chunk = shortBuffer
                }

                if (mode == CaptureMode.WAKE_WORD && lingerFlag.get()) {
                    // Wake word already detected: keep listening for the
                    // command capture that is about to take over.
                    if (lingerQueue.size < WAKE_HANDOFF_MAX_CHUNKS) {
                        lingerQueue.add(chunk.copyOf(readCount))
                    }
                    continue
                }

                val nowMs = SystemClock.elapsedRealtime()
                val completedSegment = voskRecognizer.acceptWaveForm(chunk, readCount)

                if (mode == CaptureMode.WAKE_WORD) {
                    if (completedSegment) {
                        val text = extractJsonText(voskRecognizer.result, "text")
                        if (text.isNotEmpty()) {
                            emitEvent(
                                toWakeWord = true,
                                type = "result",
                                rawJson = buildTextJson(text),
                                isFinal = true,
                            )
                        }
                        lastPartial = ""
                    } else {
                        val partial = extractJsonText(voskRecognizer.partialResult, "partial")
                        if (partial.isNotEmpty() && partial != lastPartial) {
                            lastPartial = partial
                            emitEvent(
                                toWakeWord = true,
                                type = "partial",
                                rawJson = buildTextJson(partial),
                                isFinal = false,
                            )
                        }
                    }
                    continue
                }

                // CaptureMode.COMMAND: accumulate across natural pauses before finalizing.
                if (completedSegment) {
                    val segment = extractJsonText(voskRecognizer.result, "text")
                    if (segment.isNotEmpty()) {
                        appendWithSpace(accumulated, segment)
                        hasHeardSpeech = true
                        lastSpeechMs = nowMs
                    }
                    lastPartial = ""
                    val combined = accumulated.toString().trim()
                    if (combined.isNotEmpty() && combined != lastEmitted) {
                        lastEmitted = combined
                        emitEvent(
                            toWakeWord = false,
                            type = "partial",
                            rawJson = buildTextJson(combined),
                            isFinal = false,
                        )
                    }
                } else {
                    val partial = extractJsonText(voskRecognizer.partialResult, "partial")
                    if (partial.isNotEmpty()) {
                        if (partial != lastPartial) {
                            lastSpeechMs = nowMs
                            lastPartial = partial
                        }
                        hasHeardSpeech = true
                        val combined = joinParts(accumulated.toString(), partial)
                        if (combined.isNotEmpty() && combined != lastEmitted) {
                            lastEmitted = combined
                            emitEvent(
                                toWakeWord = false,
                                type = "partial",
                                rawJson = buildTextJson(combined),
                                isFinal = false,
                            )
                        }
                    }
                }

                val silenceExceeded = hasHeardSpeech &&
                    (nowMs - lastSpeechMs >= COMMAND_TRAILING_SILENCE_MS)
                val maxDurationExceeded = nowMs - startMs >= COMMAND_MAX_DURATION_MS
                val initialTimeout = !hasHeardSpeech &&
                    (nowMs - startMs >= COMMAND_INITIAL_SILENCE_MS)

                if (silenceExceeded || (maxDurationExceeded && hasHeardSpeech)) {
                    val tail = extractJsonText(voskRecognizer.finalResult, "text")
                    if (tail.isNotEmpty()) {
                        appendWithSpace(accumulated, tail)
                    }
                    val finalText = accumulated.toString().trim()
                    emitEvent(
                        toWakeWord = false,
                        type = "final",
                        rawJson = buildTextJson(finalText),
                        isFinal = true,
                    )
                    break
                } else if (initialTimeout || maxDurationExceeded) {
                    emitEvent(
                        toWakeWord = false,
                        type = "timeout",
                        rawJson = "{\"text\":\"\"}",
                        isFinal = true,
                    )
                    break
                }
            }
        } catch (e: Exception) {
            if (!stopFlag.get()) {
                val code = if (mode == CaptureMode.WAKE_WORD) "WAKE_WORD_ERROR" else "VOSK_ERROR"
                mainHandler.post {
                    val sink = if (mode == CaptureMode.WAKE_WORD) wakeWordEventSink else eventSink
                    sink?.error(
                        code,
                        e.message ?: "Erreur pendant la reconnaissance vocale.",
                        null,
                    )
                }
            }
        } finally {
            // On a hand-over the recorder and its effects stay alive: the
            // command capture reuses them without any audio gap.
            if (!handOffFlag.get()) {
                agc?.runCatching { release() }
                noiseSuppressor?.runCatching { release() }
                recorder.runCatching {
                    stop()
                    release()
                }
            }
            voskRecognizer.runCatching { close() }
        }
    }

    private fun applySoftwareGain(
        buffer: ShortArray,
        length: Int,
        previousGain: Float,
    ): Float {
        var sumSq = 0.0
        for (i in 0 until length) {
            val sample = buffer[i].toDouble()
            sumSq += sample * sample
        }
        val rms = sqrt(sumSq / length)
        val targetGain = if (rms > MIN_SPEECH_RMS && rms < TARGET_RMS) {
            (TARGET_RMS / rms).toFloat().coerceIn(1.0f, MAX_SOFTWARE_GAIN)
        } else {
            1.0f
        }
        val smoothedGain = previousGain * 0.7f + targetGain * 0.3f
        if (smoothedGain > 1.03f) {
            for (i in 0 until length) {
                val scaled = (buffer[i] * smoothedGain).toInt()
                    .coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt())
                buffer[i] = scaled.toShort()
            }
        }
        return smoothedGain
    }

    private fun extractJsonText(rawJson: String?, key: String): String {
        if (rawJson.isNullOrBlank()) return ""
        return try {
            JSONObject(rawJson).optString(key, "").trim()
        } catch (_: Exception) {
            ""
        }
    }

    private fun buildTextJson(text: String): String =
        JSONObject().put("text", text).toString()

    private fun appendWithSpace(builder: StringBuilder, text: String) {
        if (builder.isNotEmpty()) {
            builder.append(' ')
        }
        builder.append(text)
    }

    private fun joinParts(prefix: String, suffix: String): String {
        val a = prefix.trim()
        val b = suffix.trim()
        if (a.isEmpty()) return b
        if (b.isEmpty()) return a
        return "$a $b"
    }

    private fun stopCapture(modeFilter: CaptureMode?, result: Result) {
        workerExecutor.execute {
            if (modeFilter == null || activeMode == modeFilter) {
                stopCaptureInternal()
            }
            mainHandler.post { result.success(null) }
        }
    }

    private fun disposeNative(result: Result) {
        workerExecutor.execute {
            releaseResourcesInternal()
            mainHandler.post { result.success(null) }
        }
    }

    private fun stopCaptureInternal() {
        activeStopFlag?.set(true)
        activeRecorder?.runCatching { stop() }
        val thread = activeCaptureThread
        if (thread != null && thread.isAlive && thread !== Thread.currentThread()) {
            runCatching { thread.join(600) }
        }
        clearActiveCapture()
    }

    private fun clearActiveCapture() {
        activeStopFlag = null
        activeRecorder = null
        activeCaptureThread = null
        activeMode = null
        activeAgc = null
        activeNoiseSuppressor = null
        activeLingerFlag = null
        activeHandOffFlag = null
        activeLingerQueue = null
        lingerGeneration++
    }

    /**
     * Stops wake-word recognition but keeps the microphone open for
     * [WAKE_HANDOFF_LINGER_MS], buffering audio for a command capture that
     * usually starts a few hundred milliseconds later. Released automatically
     * when no command capture takes over in time.
     */
    private fun lingerWakeCapture(result: Result) {
        workerExecutor.execute {
            val lingerFlag = activeLingerFlag
            if (activeMode != CaptureMode.WAKE_WORD || lingerFlag == null) {
                stopCaptureInternal()
                mainHandler.post { result.success(null) }
                return@execute
            }
            lingerFlag.set(true)
            val generation = lingerGeneration
            mainHandler.postDelayed(
                {
                    workerExecutor.execute {
                        if (generation == lingerGeneration &&
                            activeMode == CaptureMode.WAKE_WORD
                        ) {
                            stopCaptureInternal()
                        }
                    }
                },
                WAKE_HANDOFF_LINGER_MS,
            )
            mainHandler.post { result.success(null) }
        }
    }

    /**
     * Takes over a lingering wake-word capture: stops its thread without
     * releasing the recorder and returns the recorder, its audio effects and
     * the audio buffered since the wake word. Returns `null` when there is
     * nothing to take over (no linger, other sample rate, thread stuck).
     * Must run on [workerExecutor].
     */
    private fun takeLingeringWakeCapture(sampleRate: Float): WakeHandOff? {
        val lingerFlag = activeLingerFlag
        val handOffFlag = activeHandOffFlag
        val recorder = activeRecorder
        val queue = activeLingerQueue
        if (activeMode != CaptureMode.WAKE_WORD ||
            lingerFlag?.get() != true ||
            handOffFlag == null ||
            recorder == null ||
            queue == null ||
            activeSampleRate != sampleRate
        ) {
            return null
        }

        handOffFlag.set(true)
        activeStopFlag?.set(true)
        val thread = activeCaptureThread
        if (thread != null && thread.isAlive && thread !== Thread.currentThread()) {
            runCatching { thread.join(600) }
        }
        if (thread != null && thread.isAlive) {
            // The capture thread did not exit: fall back to a clean restart.
            handOffFlag.set(false)
            stopCaptureInternal()
            return null
        }

        val handOff = WakeHandOff(
            recorder = recorder,
            agc = activeAgc,
            noiseSuppressor = activeNoiseSuppressor,
            chunkShorts = activeChunkShorts,
            preroll = queue.toList(),
        )
        clearActiveCapture()
        return handOff
    }

    private fun releaseResourcesInternal() {
        stopCaptureInternal()
        voskModel?.runCatching { close() }
        voskModel = null
        loadedModelPath = null
    }

    private fun emitEvent(
        toWakeWord: Boolean,
        type: String,
        rawJson: String,
        isFinal: Boolean,
    ) {
        val payload = hashMapOf<String, Any>(
            "type" to type,
            "rawJson" to rawJson,
            "isFinal" to isFinal,
        )
        mainHandler.post {
            val sink = if (toWakeWord) wakeWordEventSink else eventSink
            sink?.success(payload)
        }
    }
}
