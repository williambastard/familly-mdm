package org.familly.mdm

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import org.json.JSONObject
import java.io.File
import java.net.URI
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.security.MessageDigest
import java.util.concurrent.Executors
import java.util.concurrent.Future
import java.util.concurrent.TimeUnit
import javax.net.ssl.HttpsURLConnection


/** Bind credentials to the original HTTPS origin and approval, including
 * for a deletion retried after a restart. */
internal class ArchiveEndpoint(
    private val server: String, private val channel: String, private val credential: ByteArray, val issued: Long,
) {
    val slot = MessageDigest.getInstance("SHA-256").digest(credential).updateHex().take(32)
    private val root = URI(server).run {
        require(issued > 0 && credential.size == 32 && channel.matches(Regex("[0-9a-f]{32}")))
        require(scheme.equals("https", true) && !host.isNullOrBlank() && rawUserInfo == null &&
            rawQuery == null && rawFragment == null && !rawAuthority.endsWith(':') &&
            (port == -1 || port in 1..65535)) { "Adresse du relais invalide." }
        toASCIIString().trimEnd('/') + "/v1/$channel/apks/$slot"
    }

    fun connect(path: String, authorization: String,
                open: (java.net.URL) -> HttpsURLConnection = { it.openConnection() as HttpsURLConnection }) =
        open(URI(root + path).toURL()).apply {
            instanceFollowRedirects = false
            useCaches = false
            connectTimeout = 10_000
            readTimeout = 30_000
            setRequestProperty("Authorization", authorization)
            setRequestProperty("X-Familly-Archive", credential.updateHex())
            setRequestProperty("X-Familly-Approval", issued.toString())
            setRequestProperty("Accept-Encoding", "identity")
        }

    fun receipt(authorization: String): String = JSONObject()
        .put("server", server).put("channel", channel).put("authorization", authorization)
        .put("credential", credential.updateHex()).put("issued", issued).toString()

    companion object {
        fun delete(receipt: String, removed: Long) {
            val proof = JSONObject(receipt)
            val endpoint = ArchiveEndpoint(proof.getString("server"), proof.getString("channel"),
                proof.getString("credential").chunked(2).map { it.toInt(16).toByte() }.toByteArray(),
                proof.getLong("issued"))
            val connection = endpoint.connect("", proof.getString("authorization"))
            try {
                connection.requestMethod = "DELETE"
                connection.setRequestProperty("X-Familly-Removed", maxOf(removed, endpoint.issued).toString())
                // A missing root is insufficient: only 204 confirms revocation of future writes.
                check(connection.responseCode == 204)
            } finally {
                connection.disconnect()
            }
        }
    }
}

/** Receipts survive history pruning. No package name, APK, family key or
 * archive decryption key is needed to retry a queued deletion. */
internal class ArchiveReceipts(
    private val directory: File,
    private val storage: (File) -> FamilyStorage = { FamilyStorage.archiveReceipt(it) },
) {
    constructor(context: Context) : this(File(context.noBackupFilesDir, "archive-receipts"))

    private fun prefix(name: String) =
        MessageDigest.getInstance("SHA-256").digest(name.toByteArray()).updateHex() + ":"
    private fun files() = directory.listFiles().orEmpty()
    private fun active(name: String): List<File> {
        val prefix = prefix(name)
        return files().filter { it.name.startsWith(prefix) }
    }
    fun contains(name: String) = active(name).isNotEmpty()
    private fun pending() = files().filter { it.name.startsWith("remove:") }
    fun pendingIds() = pending().mapTo(mutableSetOf()) { it.name.substringBeforeLast(':').substringAfterLast(':') }
    fun hasPending(slot: String) = pending().any { it.name.startsWith("remove:$slot:") }
    fun hasPending() = pending().isNotEmpty()

    fun remember(name: String, id: String, endpoint: ArchiveEndpoint, authorization: () -> String) {
        require(FamilyLink.managedRequestId.matches(id))
        val file = File(directory, "${prefix(name)}${endpoint.slot}:$id")
        if (file.isFile) return
        check(directory.isDirectory || directory.mkdirs())
        storage(file).write(endpoint.receipt(authorization()))
    }

    fun forget(name: String, id: String) {
        active(name).filter { it.name.endsWith(":$id") }.forEach { Files.deleteIfExists(it.toPath()) }
    }

    fun clearActive() {
        files().filterNot { it.name.startsWith("remove:") }.forEach { Files.deleteIfExists(it.toPath()) }
    }

    fun queueAll(removed: Long) {
        files().filterNot { it.name.startsWith("remove:") }.forEach { enqueue(it, removed) }
    }

    fun retire(id: String, removed: Long) {
        files().filter { !it.name.startsWith("remove:") && it.name.endsWith(":$id")
        }.forEach { enqueue(it, removed) }
    }

    private fun enqueue(file: File, removed: Long) {
        val pending = File(directory, "remove:${file.name.substringAfter(':')}:$removed")
        Files.move(file.toPath(), pending.toPath(), StandardCopyOption.ATOMIC_MOVE)
    }

    fun queue(name: String, removed: Long): Set<String> {
        val ids = mutableSetOf<String>()
        for (file in active(name)) {
            val suffix = file.name.substringAfter(':')
            enqueue(file, removed)
            ids.add(suffix.substringAfter(':'))
        }
        return ids
    }

    fun drain(send: (String, Long) -> Unit = ArchiveEndpoint.Companion::delete): Boolean {
        var changed = false
        for (file in pending()) {
            if (Thread.currentThread().isInterrupted) break
            try {
                send(checkNotNull(storage(file).read()), file.name.substringAfterLast(':').toLong())
                Files.deleteIfExists(file.toPath())
                changed = true
            } catch (_: Exception) {
                // Leave this receipt for the next job. A different relay may still be reachable.
                continue
            }
        }
        return changed
    }
}

class ArchiveRemovalJob : JobService() {
    companion object {
        private const val JOB = 7122
        private val worker = Executors.newSingleThreadScheduledExecutor()
        private var retry: Future<*>? = null
        private var delaySeconds = 30L

        private fun drain(receipts: ArchiveReceipts) {
            if (receipts.drain()) ArchiveSync.refresh()
            // Android can batch a ready persisted job for several minutes. While
            // running, retry on this same serial worker without waking the device.
            if (!receipts.hasPending()) {
                retry?.cancel(false)
                retry = null
                delaySeconds = 30L
            } else if (retry == null) {
                retry = worker.schedule({
                    retry = null
                    delaySeconds = minOf(900L, delaySeconds * 2)
                    drain(receipts)
                }, delaySeconds, TimeUnit.SECONDS)
            }
        }

        fun schedule(context: Context, immediate: Boolean = false) {
            val receipts = ArchiveReceipts(context)
            if (!receipts.hasPending()) return
            if (immediate) worker.execute { drain(receipts) }
            val scheduler = context.getSystemService(JobScheduler::class.java)
            if (scheduler.getPendingJob(JOB) == null) {
                scheduler.schedule(JobInfo.Builder(JOB, ComponentName(context, ArchiveRemovalJob::class.java))
                    .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                    .setPersisted(true)
                    .setBackoffCriteria(30_000, JobInfo.BACKOFF_POLICY_EXPONENTIAL)
                    .build())
            }
        }
    }

    private var running: Future<*>? = null

    override fun onStartJob(params: JobParameters): Boolean {
        running = worker.submit {
            val receipts = ArchiveReceipts(applicationContext)
            drain(receipts)
            if (!Thread.currentThread().isInterrupted) jobFinished(params, receipts.hasPending())
        }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        running?.cancel(true)
        return true
    }
}
