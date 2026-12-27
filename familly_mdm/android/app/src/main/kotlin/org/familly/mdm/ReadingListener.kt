package org.familly.mdm

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Foreground only. Never fall back to a recognizer that could send a child's voice to a server. */
internal class ReadingListener(
    private val activity: MainActivity, messenger: BinaryMessenger,
    requestPermission: (MethodChannel.Result) -> Unit,
) {
    private val channel = MethodChannel(messenger, "org.familly.mdm/reading")
    private val handler = Handler(Looper.getMainLooper())
    private var active: Session? = null
    private var recognizer: SpeechRecognizer? = null

    init {
        channel.setMethodCallHandler { call, result ->
            val id = call.argument<String>("id").orEmpty()
            when (call.method) {
                "stop" -> {
                    if (active?.id == id) stop()
                    result.success(null)
                }
                "permission", "start" -> {
                    val progress = current(id)
                    when {
                        progress == null || progress.complete -> result.error("expired", "Lecture terminée.", null)
                        Build.VERSION.SDK_INT < 31 || !runCatching {
                            SpeechRecognizer.isOnDeviceRecognitionAvailable(activity)
                        }.getOrDefault(false) -> result.error("offline", "Lecture vocale locale indisponible.", null)
                        call.method == "permission" -> requestPermission(result)
                        activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED ->
                            result.error("denied", "Micro non autorisé.", null)
                        else -> {
                            stop()
                            result.success(null)
                            Session(id, progress).also { active = it }.listen()
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun current(id: String) =
        if (MainActivity.foreground === activity && !activity.parentSession && ScreenTime.interactive(activity))
            ScreenTime.reading(activity, id) else null

    fun checkTurn() {
        active?.let { if (current(it.id) !== it.progress) stop() }
    }

    fun close() {
        stop()
        channel.setMethodCallHandler(null)
    }

    fun stop(status: String = "paused") {
        val session = active ?: return
        active = null
        handler.removeCallbacksAndMessages(null)
        release()
        session.send(status)
    }

    private fun release() {
        val previous = recognizer
        recognizer = null
        runCatching { previous?.cancel() }
        runCatching { previous?.destroy() }
    }

    private inner class Session(val id: String, val progress: ReadingProgress) {
        fun send(status: String) {
            channel.invokeMethod("progress", mapOf("id" to id, "read" to progress.count, "status" to status))
        }

        fun listen() {
            if (active !== this) return
            if (Build.VERSION.SDK_INT < 31 || current(id) !== progress) return stop()
            val start = progress.count
            try {
                val engine = SpeechRecognizer.createOnDeviceSpeechRecognizer(activity)
                recognizer = engine
                engine.setRecognitionListener(object : RecognitionListener {
                    private fun live() = active === this@Session && recognizer === engine

                    private fun update(results: Bundle?, final: Boolean) {
                        if (!live()) return
                        if (current(id) !== progress) return stop()
                        progress.hear(start, results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION).orEmpty())
                        when {
                            progress.complete -> stop("done")
                            !final -> send("listening")
                            progress.count == start -> stop("retry")
                            else -> {
                                release()
                                send("resuming")
                                handler.postDelayed({ listen() }, 300)
                            }
                        }
                    }

                    override fun onPartialResults(partialResults: Bundle?) = update(partialResults, false)
                    override fun onResults(results: Bundle?) = update(results, true)
                    override fun onReadyForSpeech(params: Bundle?) { if (live()) send("listening") }
                    override fun onError(error: Int) {
                        if (!live()) return
                        stop(when (error) {
                            SpeechRecognizer.ERROR_SPEECH_TIMEOUT, SpeechRecognizer.ERROR_NO_MATCH -> "retry"
                            SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "denied"
                            else -> "offline"
                        })
                    }
                    override fun onBeginningOfSpeech() {}
                    override fun onRmsChanged(rmsdB: Float) {}
                    override fun onBufferReceived(buffer: ByteArray?) {}
                    override fun onEndOfSpeech() {}
                    override fun onEvent(eventType: Int, params: Bundle?) {}
                })
                engine.startListening(Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                    putExtra(RecognizerIntent.EXTRA_LANGUAGE, "fr-FR")
                    putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                    putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                    putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
                    putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 3)
                })
            } catch (_: RuntimeException) {
                stop("offline")
            }
        }
    }
}
