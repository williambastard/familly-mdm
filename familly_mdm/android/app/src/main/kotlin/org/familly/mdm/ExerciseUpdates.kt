package org.familly.mdm

import android.content.Context
import android.util.Log
import java.io.File
import java.util.concurrent.Executor
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/** The only information requested from the server is the common catalog for all grades. */
internal object ExerciseUpdates {
    val worker: Executor = Executors.newSingleThreadExecutor()
    private val checking = AtomicBoolean()
    private val available get() = BuildConfig.UPDATE_ORIGIN.isNotEmpty()
    private var instance: ExerciseStore? = null

    @Synchronized
    private fun store(context: Context): ExerciseStore = instance ?: ExerciseStore(
        File(context.noBackupFilesDir, "exercises-v2.bin"),
        context.assets.open("exercises.zip").use { it.readBytes() },
        expanded = true,
    ).also { instance = it }

    private fun status(context: Context) = context.getSharedPreferences("exercise_updates_v2", Context.MODE_PRIVATE)

    fun catalog(context: Context) = store(context).active.catalog

    fun snapshot(context: Context): Map<String, Any> {
        val edition = store(context).active
        val prefs = status(context)
        return mapOf(
            "version" to edition.catalog.version, "downloaded" to edition.downloaded,
            "perGrade" to edition.catalog.bankSizePerGrade,
            "available" to available, "checkedAt" to prefs.getLong("checkedAt", 0),
            "failed" to prefs.getBoolean("failed", false),
        )
    }

    fun refreshIfDue(context: Context) {
        if (!available || checking.get()) return
        val app = context.applicationContext
        worker.execute { checkForUpdates(app) }
    }

    fun checkForUpdates(context: Context, manual: Boolean = false): String {
        if (!available || !ScreenTime.managed(context)) return "Base MDM indisponible sur cet appareil."
        val prefs = status(context)
        val interval = if (prefs.getBoolean("failed", false)) 5 * 60_000L else 55 * 60_000L
        val age = System.currentTimeMillis() - prefs.getLong("checkedAt", 0)
        if (!manual && age in 0 until interval) return "Vérification récente."
        if (!checking.compareAndSet(false, true)) return "Vérification déjà en cours."
        var failed = false
        return try {
            val store = store(context)
            val updated = store.update(UpdateServer(BuildConfig.UPDATE_ORIGIN))
            if (updated) "Base d’exercices mise à jour · version ${store.active.catalog.version}."
            else "La base d’exercices est à jour."
        } catch (e: Exception) {
            failed = true
            Log.w("FamillyExercises", "Actualisation différée (${e.javaClass.simpleName}).")
            "Vérification impossible. La base actuelle reste disponible."
        } finally {
            prefs.edit().putLong("checkedAt", System.currentTimeMillis()).putBoolean("failed", failed).apply()
            checking.set(false)
        }
    }
}
