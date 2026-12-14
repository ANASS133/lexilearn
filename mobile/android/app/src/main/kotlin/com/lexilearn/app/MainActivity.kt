package com.lexilearn.app

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaPlayer
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import com.lexilearn.app.widgets.WidgetStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "lexilearn/native"
    private val speechChannelName = "lexilearn/speech"
    private val recordAudioRequestCode = 4091
    private val userAgent = "LexiLearn/1.0 (Android)"
    private val mainHandler = Handler(Looper.getMainLooper())

    private var methodChannel: MethodChannel? = null
    private var speechChannel: MethodChannel? = null
    private var pendingCapturedText: String? = null
    private var pendingWidgetAction: Map<String, String>? = null
    private var mediaPlayer: MediaPlayer? = null
    private var pendingAudioResult: MethodChannel.Result? = null
    private var prepareTimeoutRunnable: Runnable? = null
    private var audioFocusRequest: AudioFocusRequest? = null
    private var speechRecognizer: SpeechRecognizer? = null
    private var pendingSpeechLocale: String? = null
    private var isSpeechListening: Boolean = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        extractTextFromIntent(intent, notifyFlutter = false)
        extractWidgetActionFromIntent(intent, notifyFlutter = false)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        extractTextFromIntent(intent, notifyFlutter = true)
        extractWidgetActionFromIntent(intent, notifyFlutter = true)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        methodChannel = channel

        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "consumeCapturedText" -> {
                    val text = pendingCapturedText
                    pendingCapturedText = null
                    result.success(text)
                }
                "consumeWidgetAction" -> {
                    val action = pendingWidgetAction
                    pendingWidgetAction = null
                    result.success(action)
                }
                "updateHomeWidgets" -> {
                    val wordsJson = call.argument<String>("wordsJson") ?: "[]"
                    val todayReviews = call.argument<Int>("todayReviews") ?: 0
                    val dailyGoal = call.argument<Int>("dailyGoal") ?: 20
                    val dueCount = call.argument<Int>("dueCount") ?: 0
                    val overdueCount = call.argument<Int>("overdueCount") ?: 0
                    val weakCount = call.argument<Int>("weakCount") ?: 0
                    val newCount = call.argument<Int>("newCount") ?: 0
                    val totalCount = call.argument<Int>("totalCount") ?: 0
                    WidgetStore.saveSnapshot(
                        context = applicationContext,
                        wordsJson = wordsJson,
                        todayReviews = todayReviews,
                        dailyGoal = dailyGoal,
                        dueCount = dueCount,
                        overdueCount = overdueCount,
                        weakCount = weakCount,
                        newCount = newCount,
                        totalCount = totalCount,
                    )
                    result.success(true)
                }
                "playAudioUrl" -> {
                    val url = call.argument<String>("url")
                    if (url.isNullOrBlank()) {
                        result.success(false)
                    } else {
                        playRemoteAudio(url, result)
                    }
                }
                "stopAudio" -> {
                    releasePlayer(pendingSuccess = false)
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        val sttChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, speechChannelName)
        speechChannel = sttChannel
        sttChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "isAvailable" -> {
                    result.success(SpeechRecognizer.isRecognitionAvailable(this))
                }
                "startListening" -> {
                    val locale = call.argument<String>("locale") ?: "en-US"
                    startSpeechRecognition(locale, result)
                }
                "stopListening" -> {
                    stopSpeechRecognition()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun hasRecordAudioPermission(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
        } else {
            true
        }
    }

    private fun startSpeechRecognition(locale: String, result: MethodChannel.Result) {
        if (!SpeechRecognizer.isRecognitionAvailable(this)) {
            result.success(
                mapOf(
                    "started" to false,
                    "error" to "Speech recognition is not available on this device. Install or enable Google Speech Services.",
                ),
            )
            return
        }

        if (!hasRecordAudioPermission()) {
            pendingSpeechLocale = locale
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), recordAudioRequestCode)
            }
            result.success(mapOf("started" to false, "permissionRequested" to true))
            return
        }

        launchRecognizerOnMainThread(locale)
        result.success(mapOf("started" to true))
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == recordAudioRequestCode) {
            val locale = pendingSpeechLocale
            pendingSpeechLocale = null
            if (grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED && locale != null) {
                launchRecognizerOnMainThread(locale)
            } else {
                speechChannel?.invokeMethod(
                    "onError",
                    "Microphone permission was denied. Enable Microphone access for LexiLearn in Android Settings.",
                )
                speechChannel?.invokeMethod("onStateChanged", "idle")
            }
        }
    }

    private fun launchRecognizerOnMainThread(locale: String) {
        mainHandler.post {
            stopSpeechRecognitionInternal(notifyIdle = false)
            releasePlayer(pendingSuccess = false)

            try {
                val recognizer = SpeechRecognizer.createSpeechRecognizer(this)
                speechRecognizer = recognizer
                recognizer.setRecognitionListener(object : RecognitionListener {
                    override fun onReadyForSpeech(params: Bundle?) {
                        isSpeechListening = true
                        speechChannel?.invokeMethod("onStateChanged", "listening")
                    }

                    override fun onBeginningOfSpeech() {}
                    override fun onRmsChanged(rmsdB: Float) {}
                    override fun onBufferReceived(buffer: ByteArray?) {}
                    override fun onEndOfSpeech() {
                        isSpeechListening = false
                    }

                    override fun onError(error: Int) {
                        isSpeechListening = false
                        val msg = when (error) {
                            SpeechRecognizer.ERROR_AUDIO -> "Audio recording error."
                            SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "Microphone permission required."
                            SpeechRecognizer.ERROR_NETWORK, SpeechRecognizer.ERROR_NETWORK_TIMEOUT ->
                                "Network error during speech recognition."
                            SpeechRecognizer.ERROR_NO_MATCH -> "Didn't catch that. Tap the mic and speak clearly."
                            SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "No speech detected. Tap the mic to try again."
                            SpeechRecognizer.ERROR_RECOGNIZER_BUSY -> "Speech recognizer is busy. Try again in a moment."
                            SpeechRecognizer.ERROR_CLIENT -> ""
                            else -> "Speech recognition error ($error)."
                        }
                        if (msg.isNotEmpty()) {
                            speechChannel?.invokeMethod("onError", msg)
                        }
                        speechChannel?.invokeMethod("onStateChanged", "idle")
                    }

                    override fun onResults(results: Bundle?) {
                        isSpeechListening = false
                        val matches = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                        val best = matches?.firstOrNull()?.trim().orEmpty()
                        if (best.isNotEmpty()) {
                            speechChannel?.invokeMethod("onFinalResult", best)
                        }
                        speechChannel?.invokeMethod("onStateChanged", "idle")
                    }

                    override fun onPartialResults(partialResults: Bundle?) {
                        val matches = partialResults?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                        val partial = matches?.firstOrNull()?.trim().orEmpty()
                        if (partial.isNotEmpty()) {
                            speechChannel?.invokeMethod("onPartialResult", partial)
                        }
                    }

                    override fun onEvent(eventType: Int, params: Bundle?) {}
                })

                val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                    putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                    putExtra(RecognizerIntent.EXTRA_LANGUAGE, locale)
                    putExtra(RecognizerIntent.EXTRA_LANGUAGE_PREFERENCE, locale)
                    putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                    putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 3)
                    putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_COMPLETE_SILENCE_LENGTH_MILLIS, 2200L)
                    putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_POSSIBLY_COMPLETE_SILENCE_LENGTH_MILLIS, 1800L)
                }
                isSpeechListening = true
                speechChannel?.invokeMethod("onStateChanged", "listening")
                recognizer.startListening(intent)
            } catch (e: Exception) {
                isSpeechListening = false
                speechChannel?.invokeMethod("onError", e.message ?: "Failed to start speech recognizer.")
                speechChannel?.invokeMethod("onStateChanged", "idle")
            }
        }
    }

    private fun stopSpeechRecognition() {
        mainHandler.post {
            stopSpeechRecognitionInternal(notifyIdle = true)
        }
    }

    private fun stopSpeechRecognitionInternal(notifyIdle: Boolean) {
        val rec = speechRecognizer
        speechRecognizer = null
        isSpeechListening = false
        if (rec != null) {
            try {
                rec.stopListening()
            } catch (_: Exception) {}
            try {
                rec.cancel()
            } catch (_: Exception) {}
            try {
                rec.destroy()
            } catch (_: Exception) {}
        }
        if (notifyIdle) {
            speechChannel?.invokeMethod("onStateChanged", "idle")
        }
    }

    private fun extractTextFromIntent(intent: Intent?, notifyFlutter: Boolean) {
        if (intent == null) return
        var extracted: String? = null
        when (intent.action) {
            Intent.ACTION_PROCESS_TEXT -> {
                extracted = intent.getCharSequenceExtra(Intent.EXTRA_PROCESS_TEXT)?.toString()
            }
            Intent.ACTION_SEND -> {
                if (intent.type == "text/plain") {
                    extracted = intent.getStringExtra(Intent.EXTRA_TEXT)
                }
            }
        }
        val cleaned = extracted?.trim()
        if (!cleaned.isNullOrEmpty()) {
            intent.removeExtra(Intent.EXTRA_PROCESS_TEXT)
            intent.removeExtra(Intent.EXTRA_TEXT)
            if (notifyFlutter && methodChannel != null) {
                methodChannel?.invokeMethod("onTextCaptured", cleaned)
            } else {
                pendingCapturedText = cleaned
            }
        }
    }

    private fun extractWidgetActionFromIntent(intent: Intent?, notifyFlutter: Boolean) {
        if (intent == null) return
        val action = intent.getStringExtra(WidgetStore.EXTRA_WIDGET_ACTION)?.trim()
        if (action.isNullOrEmpty()) return
        val wordId = intent.getStringExtra(WidgetStore.EXTRA_WIDGET_WORD_ID)?.trim().orEmpty()
        intent.removeExtra(WidgetStore.EXTRA_WIDGET_ACTION)
        intent.removeExtra(WidgetStore.EXTRA_WIDGET_WORD_ID)

        val payload = buildMap<String, String> {
            put("action", action)
            if (wordId.isNotEmpty()) {
                put("wordId", wordId)
            }
        }
        if (notifyFlutter && methodChannel != null) {
            methodChannel?.invokeMethod("onWidgetAction", payload)
        } else {
            pendingWidgetAction = payload
        }
    }

    private fun playRemoteAudio(url: String, result: MethodChannel.Result) {
        releasePlayer(pendingSuccess = false)
        pendingAudioResult = result

        try {
            val speechAttributes = AudioAttributes.Builder()
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .build()

            val player = MediaPlayer()
            mediaPlayer = player
            player.setAudioAttributes(speechAttributes)
            player.setDataSource(
                applicationContext,
                Uri.parse(url),
                mapOf("User-Agent" to userAgent),
            )

            val timeout = Runnable {
                if (mediaPlayer === player && pendingAudioResult != null) {
                    releasePlayer(pendingSuccess = false)
                }
            }
            prepareTimeoutRunnable = timeout
            mainHandler.postDelayed(timeout, 4000L)

            player.setOnPreparedListener { mp ->
                mainHandler.post {
                    if (mediaPlayer !== player) return@post
                    cancelTimeout()
                    requestSpeechAudioFocus(speechAttributes)
                    try {
                        mp.start()
                        completePendingResult(true)
                    } catch (_: Exception) {
                        releasePlayer(pendingSuccess = false)
                    }
                }
            }

            player.setOnCompletionListener {
                mainHandler.post {
                    if (mediaPlayer === player) {
                        releasePlayer(pendingSuccess = false)
                    }
                }
            }

            player.setOnErrorListener { _, _, _ ->
                mainHandler.post {
                    if (mediaPlayer === player) {
                        releasePlayer(pendingSuccess = false)
                    }
                }
                true
            }

            player.prepareAsync()
        } catch (_: Exception) {
            releasePlayer(pendingSuccess = false)
        }
    }

    private fun requestSpeechAudioFocus(attributes: AudioAttributes) {
        val audioManager = getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val req = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
                .setAudioAttributes(attributes)
                .build()
            audioFocusRequest = req
            audioManager.requestAudioFocus(req)
        } else {
            @Suppress("DEPRECATION")
            audioManager.requestAudioFocus(
                null,
                AudioManager.STREAM_MUSIC,
                AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK,
            )
        }
    }

    private fun abandonSpeechAudioFocus() {
        val audioManager = getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            audioFocusRequest?.let { audioManager.abandonAudioFocusRequest(it) }
            audioFocusRequest = null
        } else {
            @Suppress("DEPRECATION")
            audioManager.abandonAudioFocus(null)
        }
    }

    private fun cancelTimeout() {
        prepareTimeoutRunnable?.let { mainHandler.removeCallbacks(it) }
        prepareTimeoutRunnable = null
    }

    private fun completePendingResult(value: Boolean) {
        val res = pendingAudioResult ?: return
        pendingAudioResult = null
        try {
            res.success(value)
        } catch (_: Exception) {}
    }

    private fun releasePlayer(pendingSuccess: Boolean) {
        cancelTimeout()
        val player = mediaPlayer
        mediaPlayer = null
        if (player != null) {
            try {
                player.stop()
            } catch (_: Exception) {}
            try {
                player.release()
            } catch (_: Exception) {}
        }
        abandonSpeechAudioFocus()
        completePendingResult(pendingSuccess)
    }

    override fun onDestroy() {
        stopSpeechRecognitionInternal(notifyIdle = false)
        releasePlayer(pendingSuccess = false)
        super.onDestroy()
    }
}
