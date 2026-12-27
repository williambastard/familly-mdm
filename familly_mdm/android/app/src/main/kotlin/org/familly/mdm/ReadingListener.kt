package org.familly.mdm

import android.Manifest
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/** Foreground only. Never fall back to a recognizer that could send a child's voice to a server. */
internal class ReadingListener(
    private val activity: MainActivity, messenger: BinaryMessenger,
    requestPermission: (MethodChannel.Result) -> Unit,
) {
    private val channel = MethodChannel(messenger, "org.familly.mdm/reading")
    private val handler = Handler(Looper.getMainLooper())
    @Volatile private var active: Session? = null

    private companion object {
        val worker = Executors.newSingleThreadExecutor()
    }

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
        session.send(status)
    }

    internal inner class Session(val id: String, val progress: ReadingProgress) {
        val cancelled get() = active !== this
        private var start = progress.count
        private val timeout = Runnable { if (!cancelled) stop("retry") }

        fun send(status: String) {
            channel.invokeMethod("progress", mapOf("id" to id, "read" to progress.count, "status" to status))
        }

        fun listen() {
            worker.execute {
                try {
                    FrenchSpeech.listen(activity.applicationContext, this)
                } catch (_: SecurityException) {
                    fail("denied")
                } catch (_: LinkageError) {
                    fail("offline")
                } catch (_: Exception) {
                    fail("offline")
                }
            }
        }

        fun fail(status: String) {
            handler.post { if (!cancelled) stop(status) }
        }

        fun ready() {
            handler.post {
                if (cancelled) return@post
                if (current(id) !== progress) return@post stop()
                send("listening")
                handler.postDelayed(timeout, 30_000)
            }
        }

        fun heard(text: String, final: Boolean) {
            handler.post {
                if (cancelled) return@post
                if (current(id) !== progress) return@post stop()
                val before = progress.count
                progress.hear(start, listOf(text))
                // Vosk starts a fresh utterance after a pause. A partial result
                // still replaces the preceding partial for this utterance.
                if (final) start = progress.count
                if (progress.complete) return@post stop("done")
                if (progress.count > before) {
                    handler.removeCallbacks(timeout)
                    handler.postDelayed(timeout, 30_000)
                    send("listening")
                }
            }
        }
    }
}
