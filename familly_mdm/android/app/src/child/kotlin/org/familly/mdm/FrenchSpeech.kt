package org.familly.mdm

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import java.io.File
import java.util.zip.ZipInputStream
import org.json.JSONObject
import org.vosk.LibVosk
import org.vosk.Model
import org.vosk.Recognizer

/** Runs serially off the UI thread. No audio or recognition result is written to disk. */
internal object FrenchSpeech {
    private const val MODEL = "vosk-model-small-fr-0.22"
    private const val RATE = 16_000

    // Vosk opens files by path. Publish only a fully unpacked, versioned directory.
    private fun modelPath(context: Context): String {
        val directory = File(context.noBackupFilesDir, MODEL)
        if (!directory.isDirectory) {
            val staging = File(context.noBackupFilesDir, "$MODEL.tmp")
            staging.deleteRecursively()
            check(staging.mkdirs())
            ZipInputStream(context.assets.open("$MODEL.zip").buffered()).use { archive ->
                while (true) {
                    val entry = archive.nextEntry ?: break
                    if (entry.isDirectory) continue
                    require(entry.name.startsWith("$MODEL/"))
                    val file = File(staging, entry.name.removePrefix("$MODEL/"))
                    require(file.canonicalPath.startsWith(staging.canonicalPath + "/"))
                    file.parentFile?.mkdirs()
                    file.outputStream().use { archive.copyTo(it) }
                }
            }
            check(staging.renameTo(directory))
        }
        return directory.absolutePath
    }

    fun listen(context: Context, session: ReadingListener.Session) {
        if (session.cancelled) return
        LibVosk.vosk_set_log_level(-1)
        Model(modelPath(context)).use { model ->
            if (session.cancelled) return
            Recognizer(model, RATE.toFloat(), session.progress.grammar()).use { recognizer ->
                // Give the decoder a silence baseline before a short initial word ("un", "au").
                recognizer.acceptWaveForm(ShortArray(4800), 4800)
                if (session.cancelled) return
                if (context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
                    return session.fail("denied")
                }
                try {
                    val channel = AudioFormat.CHANNEL_IN_MONO
                    val format = AudioFormat.ENCODING_PCM_16BIT
                    val size = AudioRecord.getMinBufferSize(RATE, channel, format)
                    check(size > 0)
                    val mic = AudioRecord(MediaRecorder.AudioSource.VOICE_RECOGNITION, RATE, channel, format,
                        maxOf(size, RATE))
                    try {
                        if (session.cancelled) return
                        mic.startRecording()
                        check(mic.recordingState == AudioRecord.RECORDSTATE_RECORDING)
                        session.ready()
                        val samples = ShortArray(RATE / 10)
                        var partial = ""
                        while (!session.cancelled) {
                            val count = mic.read(samples, 0, samples.size)
                            check(count > 0)
                            if (session.cancelled) break
                            val final = recognizer.acceptWaveForm(samples, count)
                            val text = if (final) JSONObject(recognizer.result).optString("text")
                                else JSONObject(recognizer.partialResult).optString("partial")
                            if (final || text != partial && text.isNotEmpty()) session.heard(text, final)
                            partial = if (final) "" else text
                        }
                    } finally {
                        mic.release()
                    }
                } catch (_: IllegalStateException) {
                    session.fail("microphone")
                } catch (_: IllegalArgumentException) {
                    session.fail("microphone")
                }
            }
        }
    }
}
