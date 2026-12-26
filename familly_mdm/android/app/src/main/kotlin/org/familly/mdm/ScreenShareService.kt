package org.familly.mdm

import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.PixelFormat
import android.graphics.Point
import android.graphics.drawable.Icon
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.Image
import android.media.ImageReader
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.net.ConnectivityManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.Display
import android.view.WindowManager
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.util.concurrent.Executors
import kotlin.math.roundToInt

/** One local consent, one virtual display. Neither the grant nor the images go to disk. */
class ScreenShareService : Service() {
    private class Consent(var data: Intent?, val id: Long, untilLock: Boolean) {
        val session = ScreenShareSession(untilLock, SystemClock.elapsedRealtime())
        fun valid() = current === this && !session.expired(SystemClock.elapsedRealtime())
    }

    companion object {
        private const val CHANNEL = "screen_share"
        private const val STOP = "org.familly.mdm.STOP_SHARING"
        private const val NO_NOTIFICATION = "Active les notifications de partage pour pouvoir arrêter à tout moment."
        private const val CAPTURE_ERROR = "Partage d’écran indisponible. Relance le partage depuis ce téléphone."
        private const val SEND_ERROR = "Partage interrompu. Vérifie la connexion et l’association avec le parent."

        // The worker serializes the final close with the next session's first upload.
        private val worker = Executors.newSingleThreadExecutor()
        private var nextId = 0L
        @Volatile private var current: Consent? = null
        val active: Boolean get() = current != null
        val untilLock: Boolean get() = current?.session?.untilLock == true
        @Volatile var failure: String? = null
            private set

        @Synchronized fun start(context: Context, resultCode: Int, data: Intent, untilLock: Boolean) {
            check(!active) { "Un partage est déjà en cours." }
            failure = null
            check(resultCode == Activity.RESULT_OK) { "Partage refusé." }
            val notifications = context.getSystemService(NotificationManager::class.java)
            notifications.createNotificationChannel(
                NotificationChannel(CHANNEL, "Partage d’écran", NotificationManager.IMPORTANCE_LOW)
            )
            check(notificationsAllowed(context)) { NO_NOTIFICATION }
            val consent = Consent(data, ++nextId, untilLock)
            current = consent
            try {
                // Only a reference to the in-memory request travels through Android's service queue.
                checkNotNull(context.startForegroundService(
                    Intent(context, ScreenShareService::class.java).putExtra("sessionId", consent.id)
                ))
            } catch (_: RuntimeException) {
                current = null
                failure = CAPTURE_ERROR
                error(CAPTURE_ERROR)
            }
        }

        @Synchronized fun stop(context: Context) {
            current = null
            context.stopService(Intent(context, ScreenShareService::class.java))
        }

        @Synchronized private fun clear(consent: Consent?, reason: String?) {
            if (consent != null && current === consent) {
                failure = reason
                current = null
            }
        }

        private fun notificationsAllowed(context: Context): Boolean {
            val manager = context.getSystemService(NotificationManager::class.java)
            val channel = manager.getNotificationChannel(CHANNEL) ?: return false
            return manager.areNotificationsEnabled() && channel.importance != NotificationManager.IMPORTANCE_NONE
        }
    }

    private val main = Handler(Looper.getMainLooper())
    private var consent: Consent? = null
    private var projection: MediaProjection? = null
    private var display: VirtualDisplay? = null
    private var size = 0 to 0
    @Volatile private var reader: ImageReader? = null
    private var publisher: ScreenPublisher? = null // worker only
    private var emptySince: Long? = null // worker only
    // Scratch buffers live only on the publisher worker, while the surface is attached.
    private val pacing = ScreenPacing()
    private var bitmap: Bitmap? = null
    private var packed: ByteBuffer? = null
    private var output: ByteArrayOutputStream? = null
    private var closed = false
    private val screenOff = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = end()
    }
    private val callback = object : MediaProjection.Callback() {
        override fun onStop() = end()
        override fun onCapturedContentResize(width: Int, height: Int) = resize(width, height)
    }

    override fun onBind(intent: Intent?) = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == STOP) {
            end()
            return START_NOT_STICKY
        }
        if (consent != null) return START_NOT_STICKY
        val request = current
        val data = request?.data
        if (request == null || data == null || request.id != intent?.getLongExtra("sessionId", 0)) {
            stopSelf(startId)
            return START_NOT_STICKY
        }
        consent = request
        request.data = null
        try {
            val remaining = request.session.remaining(SystemClock.elapsedRealtime())
            startForeground(7105, notification(remaining), ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION)
            check(request.valid() && ScreenTime.interactive(this))
            val filter = IntentFilter(Intent.ACTION_SCREEN_OFF)
            if (Build.VERSION.SDK_INT >= 33) registerReceiver(screenOff, filter, RECEIVER_NOT_EXPORTED)
            else registerReceiver(screenOff, filter)
            if (remaining != null) main.postDelayed({ end() }, remaining)
            val manager = getSystemService(MediaProjectionManager::class.java)
            projection = checkNotNull(manager.getMediaProjection(Activity.RESULT_OK, data))
            projection!!.registerCallback(callback, main)
            resizeToScreen()
            monitor()
            sample()
        } catch (_: RuntimeException) {
            end(CAPTURE_ERROR)
        }
        return START_NOT_STICKY
    }

    private fun notification(remaining: Long?): Notification {
        val stop = PendingIntent.getService(this, 0,
            Intent(this, ScreenShareService::class.java).setAction(STOP), PendingIntent.FLAG_IMMUTABLE)
        return Notification.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_request)
            .setContentTitle(if (remaining == null && reader == null) "Partage d’écran disponible" else "Partage d’écran en cours")
            .setContentText(if (remaining == null) "Ton parent peut voir ton écran jusqu’au verrouillage."
                else "Ton parent peut voir ton écran pendant 2 minutes maximum.")
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .setDeleteIntent(stop)
            .addAction(Notification.Action.Builder(Icon.createWithResource(this, R.drawable.ic_request),
                "Arrêter", stop).build())
            .apply {
                if (remaining != null) {
                    setWhen(System.currentTimeMillis() + remaining)
                    setUsesChronometer(true)
                    setChronometerCountDown(true)
                }
                if (Build.VERSION.SDK_INT >= 31) setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
            }.build()
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        // Android 14+ reports the actual size of the selected app or display via the callback.
        if (Build.VERSION.SDK_INT < 34 && projection != null && !closed) {
            runCatching { resizeToScreen() }.onFailure { end(CAPTURE_ERROR) }
        }
    }

    @Suppress("DEPRECATION")
    private fun resizeToScreen() {
        val screen = getSystemService(DisplayManager::class.java).getDisplay(Display.DEFAULT_DISPLAY)
            ?: return end(CAPTURE_ERROR)
        // Android 11 rejects a service's TYPE_APPLICATION window token (MANAGE_APP_TOKENS).
        val dimensions = ScreenFrame.displaySize(
            maximum = {
                if (Build.VERSION.SDK_INT < 31) null else {
                    val visual = createWindowContext(screen, WindowManager.LayoutParams.TYPE_APPLICATION, null)
                    val bounds = visual.getSystemService(WindowManager::class.java).maximumWindowMetrics.bounds
                    bounds.width() to bounds.height()
                }
            },
            real = {
                val size = Point()
                screen.getRealSize(size)
                size.x to size.y
            }
        ) ?: return end(CAPTURE_ERROR)
        resize(dimensions.first, dimensions.second)
    }

    private fun resize(width: Int, height: Int) {
        if (closed || width <= 0 || height <= 0) return
        val next = ScreenFrame.size(width, height)
        if (size == next) return
        size = next
        val (w, h) = size
        val dpi = resources.configuration.densityDpi
        try {
            val virtual = display
            if (virtual == null) {
                display = checkNotNull(projection!!.createVirtualDisplay(
                    "Familly MDM", w, h, dpi, DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR, null, null, main
                ))
                if (consent?.session?.untilLock == false) replaceReader(true)
            } else {
                virtual.resize(w, h, dpi)
                if (reader != null) replaceReader(true)
            }
        } catch (_: RuntimeException) {
            end(CAPTURE_ERROR)
        }
    }

    // Keep the one authorized display, but detach its surface when nobody is reading.
    // A new reader on return cannot deliver frames queued before the pause.
    private fun replaceReader(publish: Boolean) {
        val request = consent ?: return
        if (closed || !request.valid()) return
        val old = reader
        try {
            val (w, h) = size
            val next = if (publish) ImageReader.newInstance(w, h, PixelFormat.RGBA_8888, 2) else null
            reader = next
            display!!.surface = next?.surface
            if (request.session.untilLock && (old == null) == publish) {
                getSystemService(NotificationManager::class.java).notify(7105, notification(null))
            }
        } catch (_: RuntimeException) {
            end(CAPTURE_ERROR)
        } finally {
            if (old != null && old !== reader) worker.execute {
                old.close()
                releaseBuffers()
            }
        }
    }

    // Safety checks keep running even during a slow upload or a waiting viewer query.
    private fun monitor() {
        val request = consent ?: return
        if (closed) return
        if (!request.valid() || !ScreenTime.interactive(this)) return end()
        if (!notificationsAllowed(this)) return end(NO_NOTIFICATION)
        if (getSystemService(ConnectivityManager::class.java).activeNetwork == null) return end(SEND_ERROR)
        main.postDelayed(::monitor, 500L)
    }

    private fun sample() {
        val request = consent ?: return
        if (closed) return
        if (!request.valid()) return end()
        val source = reader
        worker.execute {
            val started = SystemClock.elapsedRealtime()
            var failureMessage = SEND_ERROR
            try {
                if (!request.valid() || source !== reader) return@execute
                val sink = publisher ?: ScreenPublisher(applicationContext, request::valid).also { publisher = it }
                sink.checkAccess()
                val publish = request.session.shouldPublish(SystemClock.elapsedRealtime(), sink::hasViewer)
                if (!request.valid() || source !== reader) return@execute
                if (publish != (source != null)) {
                    emptySince = null
                    main.post { replaceReader(publish) }
                    return@execute
                }
                if (source == null) return@execute
                failureMessage = CAPTURE_ERROR
                val capturedAt = System.currentTimeMillis()
                val frame = source.acquireLatestImage()?.use { jpeg(it) }
                if (frame == null) {
                    // A still screen can stop producing images. Request a fresh draw before the
                    // relay expires the last frame, without retaining or re-dating an old JPEG.
                    val now = SystemClock.elapsedRealtime()
                    val since = emptySince ?: now.also { emptySince = it }
                    if (now - since >= 2_000L) {
                        emptySince = null
                        main.post { if (source === reader) replaceReader(true) }
                    }
                    return@execute
                }
                emptySince = null
                if (!request.valid() || source !== reader || !ScreenTime.interactive(this)) return@execute
                failureMessage = SEND_ERROR
                sink.send(frame, capturedAt)
                pacing.uploaded(frame.size, SystemClock.elapsedRealtime() - started)
            } catch (e: FamilyRelay.RelayError) {
                main.post { end(e.message ?: SEND_ERROR) }
            } catch (_: Exception) {
                main.post { end(failureMessage) }
            } finally {
                main.post {
                    if (!closed) {
                        val elapsed = SystemClock.elapsedRealtime() - started
                        val delay = if (reader !== source) 0L else pacing.delay(elapsed, reader != null)
                        main.postDelayed(::sample, delay)
                    }
                }
            }
        }
    }

    private fun jpeg(image: Image): ByteArray {
        val plane = image.planes.single()
        check(plane.pixelStride == 4)
        val data = ScreenFrame.rgba(plane.buffer, image.width, image.height, plane.rowStride, packed)
        if (plane.rowStride != image.width * 4) packed = data
        val target = bitmap ?: Bitmap.createBitmap(image.width, image.height, Bitmap.Config.ARGB_8888)
            .also { bitmap = it }
        target.copyPixelsFromBuffer(data)
        val stream = output ?: ByteArrayOutputStream(64 * 1024).also { output = it }
        for (quality in intArrayOf(pacing.quality, 48, 28, 15)) {
            if (quality > pacing.quality) continue
            stream.reset()
            check(target.compress(Bitmap.CompressFormat.JPEG, quality, stream))
            if (stream.size() <= 240 * 1024) return stream.toByteArray()
        }
        error("Image trop volumineuse.")
    }

    private fun releaseBuffers() {
        bitmap?.recycle()
        bitmap = null
        packed = null
        output = null
    }

    private fun end(reason: String? = null) {
        if (closed) return
        closed = true
        clear(consent, reason)
        main.removeCallbacksAndMessages(null)
        runCatching { unregisterReceiver(screenOff) }
        runCatching { projection?.unregisterCallback(callback) }
        runCatching { projection?.stop() }
        runCatching { display?.release() }
        val last = reader
        reader = null
        worker.execute {
            runCatching { last?.close() }
            releaseBuffers()
            runCatching { publisher?.close() }
        }
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onDestroy() {
        end()
        super.onDestroy()
    }
}

internal object ScreenFrame {
    // Only fall back while measuring. Never retry a projection grant or create a second display.
    fun displaySize(maximum: () -> Pair<Int, Int>?, real: () -> Pair<Int, Int>): Pair<Int, Int>? {
        fun valid(size: Pair<Int, Int>) = size.first > 0 && size.second > 0
        val bounds = try {
            maximum()
        } catch (_: RuntimeException) {
            null
        }
        return bounds?.takeIf(::valid) ?: real().takeIf(::valid)
    }

    fun size(width: Int, height: Int): Pair<Int, Int> {
        val scale = minOf(1.0, 960.0 / maxOf(width, height))
        return (width * scale).roundToInt().coerceAtLeast(1) to (height * scale).roundToInt().coerceAtLeast(1)
    }

    fun rgba(pixels: ByteBuffer, width: Int, height: Int, rowStride: Int,
             reusable: ByteBuffer? = null): ByteBuffer {
        val rowBytes = width * 4
        if (rowStride == rowBytes) return pixels
        // Row padding is device-dependent and may be absent from the last row.
        val packed = reusable?.takeIf { it.capacity() == rowBytes * height }
            ?: ByteBuffer.allocate(rowBytes * height)
        packed.clear()
        val start = pixels.position()
        repeat(height) { y ->
            pixels.limit(start + y * rowStride + rowBytes)
            pixels.position(start + y * rowStride)
            packed.put(pixels)
        }
        packed.rewind()
        return packed
    }
}
