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
    private class Consent(var data: Intent?) {
        val deadline = SystemClock.elapsedRealtime() + 120_000L
    }

    companion object {
        private const val CHANNEL = "screen_share"
        private const val STOP = "org.familly.mdm.STOP_SHARING"
        private const val NO_NOTIFICATION = "Active les notifications de partage pour pouvoir arrêter à tout moment."
        private const val CAPTURE_ERROR = "Partage d’écran indisponible. Relance le partage depuis ce téléphone."
        private const val SEND_ERROR = "Partage interrompu. Vérifie la connexion et l’association avec le parent."

        // The worker serializes the final close with the next session's first upload.
        private val worker = Executors.newSingleThreadExecutor()
        @Volatile private var current: Consent? = null
        val active: Boolean get() = current != null
        @Volatile var failure: String? = null
            private set

        @Synchronized fun start(context: Context, resultCode: Int, data: Intent) {
            check(!active) { "Un partage est déjà en cours." }
            failure = null
            check(resultCode == Activity.RESULT_OK) { "Partage refusé." }
            val notifications = context.getSystemService(NotificationManager::class.java)
            notifications.createNotificationChannel(
                NotificationChannel(CHANNEL, "Partage d’écran", NotificationManager.IMPORTANCE_LOW)
            )
            check(notificationsAllowed(context)) { NO_NOTIFICATION }
            val consent = Consent(data)
            current = consent
            try {
                // Only a reference to the in-memory request travels through Android's service queue.
                checkNotNull(context.startForegroundService(
                    Intent(context, ScreenShareService::class.java).putExtra("deadline", consent.deadline)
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
    @Volatile private var reader: ImageReader? = null
    private var publisher: ScreenPublisher? = null // worker only
    private var busy = false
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
        if (request == null || data == null || request.deadline != intent?.getLongExtra("deadline", 0)) {
            stopSelf(startId)
            return START_NOT_STICKY
        }
        consent = request
        request.data = null
        try {
            val remaining = request.deadline - SystemClock.elapsedRealtime()
            startForeground(7105, notification(remaining), ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION)
            check(remaining > 0 && current === request && ScreenTime.interactive(this))
            val filter = IntentFilter(Intent.ACTION_SCREEN_OFF)
            if (Build.VERSION.SDK_INT >= 33) registerReceiver(screenOff, filter, RECEIVER_NOT_EXPORTED)
            else registerReceiver(screenOff, filter)
            main.postDelayed({ end() }, remaining)
            val manager = getSystemService(MediaProjectionManager::class.java)
            projection = checkNotNull(manager.getMediaProjection(Activity.RESULT_OK, data))
            projection!!.registerCallback(callback, main)
            resizeToScreen()
            sample()
        } catch (_: RuntimeException) {
            end(CAPTURE_ERROR)
        }
        return START_NOT_STICKY
    }

    private fun notification(remaining: Long): Notification {
        val stop = PendingIntent.getService(this, 0,
            Intent(this, ScreenShareService::class.java).setAction(STOP), PendingIntent.FLAG_IMMUTABLE)
        return Notification.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_request)
            .setContentTitle("Partage d’écran en cours")
            .setContentText("Ton parent peut voir ton écran. Arrêt automatique après 2 minutes.")
            .setWhen(System.currentTimeMillis() + remaining)
            .setUsesChronometer(true)
            .setChronometerCountDown(true)
            .setOngoing(true)
            .setDeleteIntent(stop)
            .addAction(Notification.Action.Builder(Icon.createWithResource(this, R.drawable.ic_request),
                "Arrêter", stop).build())
            .apply {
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
        if (Build.VERSION.SDK_INT >= 30) {
            val visual = createDisplayContext(screen).createWindowContext(WindowManager.LayoutParams.TYPE_APPLICATION, null)
            val bounds = visual.getSystemService(WindowManager::class.java).maximumWindowMetrics.bounds
            resize(bounds.width(), bounds.height())
        } else {
            val size = Point()
            screen.getRealSize(size)
            resize(size.x, size.y)
        }
    }

    private fun resize(width: Int, height: Int) {
        if (closed || width <= 0 || height <= 0) return
        val (w, h) = ScreenFrame.size(width, height)
        val old = reader
        if (old?.width == w && old.height == h) return
        val dpi = resources.configuration.densityDpi
        try {
            val next = ImageReader.newInstance(w, h, PixelFormat.RGBA_8888, 2)
            reader = next
            if (old != null) worker.execute { old.close() }
            val virtual = display
            if (virtual == null) {
                display = checkNotNull(projection!!.createVirtualDisplay(
                    "Familly MDM", w, h, dpi, DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR, next.surface, null, main
                ))
            } else {
                virtual.resize(w, h, dpi)
                virtual.surface = next.surface
            }
        } catch (_: RuntimeException) {
            end(CAPTURE_ERROR)
        }
    }

    private fun sample() {
        val session = consent ?: return
        if (closed) return
        if (current !== session || SystemClock.elapsedRealtime() >= session.deadline || !ScreenTime.interactive(this)) {
            return end()
        }
        if (!notificationsAllowed(this)) return end(NO_NOTIFICATION)
        if (getSystemService(ConnectivityManager::class.java).activeNetwork == null) return end(SEND_ERROR)
        main.postDelayed(::sample, 500L)
        val source = reader ?: return
        if (busy) return // No backlog of old frames if the connection slows down.
        busy = true
        worker.execute {
            var failureMessage = CAPTURE_ERROR
            try {
                if (current !== session || source !== reader) return@execute
                val frame = source.acquireLatestImage()?.use { jpeg(it) }
                failureMessage = SEND_ERROR
                // A static screen may not produce a new image. Still stop on loss of eligibility.
                if (frame == null) {
                    check(ScreenPublisher.eligible(applicationContext))
                    return@execute
                }
                if (current !== session || source !== reader || SystemClock.elapsedRealtime() >= session.deadline ||
                    !ScreenTime.interactive(this)) return@execute
                val sink = publisher ?: ScreenPublisher(applicationContext).also { publisher = it }
                sink.send(frame)
            } catch (_: Exception) {
                main.post { end(failureMessage) }
            } finally {
                main.post { busy = false }
            }
        }
    }

    private fun jpeg(image: Image): ByteArray {
        val plane = image.planes.single()
        check(plane.pixelStride == 4)
        val data = ScreenFrame.rgba(plane.buffer, image.width, image.height, plane.rowStride)
        val bitmap = Bitmap.createBitmap(image.width, image.height, Bitmap.Config.ARGB_8888)
        try {
            bitmap.copyPixelsFromBuffer(data)
            val output = ByteArrayOutputStream()
            for (quality in intArrayOf(72, 48, 28, 15)) {
                output.reset()
                check(bitmap.compress(Bitmap.CompressFormat.JPEG, quality, output))
                if (output.size() <= 240 * 1024) return output.toByteArray()
            }
            error("Image trop volumineuse.")
        } finally {
            bitmap.recycle()
        }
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
    fun size(width: Int, height: Int): Pair<Int, Int> {
        val scale = minOf(1.0, 960.0 / maxOf(width, height))
        return (width * scale).roundToInt().coerceAtLeast(1) to (height * scale).roundToInt().coerceAtLeast(1)
    }

    fun rgba(pixels: ByteBuffer, width: Int, height: Int, rowStride: Int): ByteBuffer {
        val rowBytes = width * 4
        if (rowStride == rowBytes) return pixels
        // Row padding is device-dependent and may be absent from the last row.
        val packed = ByteBuffer.allocate(rowBytes * height)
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
