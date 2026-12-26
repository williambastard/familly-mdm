package org.familly.mdm

import android.content.Context
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import android.widget.Toast
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.Future

/** Prepare a new, file-bound request. A prior Play answer can never approve this APK. */
internal object FdroidRequests {
    private val network = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val repository = UpdateServer("https://f-droid.org")
    private class Work(val name: String, val fromClick: Boolean) {
        var task: Future<*>? = null
    }
    @Volatile private var active: Work? = null
    // Read and written only on MainActivity.worker.
    private var state = emptyMap<String, String>()

    fun snapshot() = state

    private fun notifyChange(context: Context, text: String? = null) {
        main.post {
            MainActivity.foreground?.requestsChanged()
            if (text != null) Toast.makeText(context, text, Toast.LENGTH_LONG).show()
        }
    }

    @Suppress("DEPRECATION")
    private fun alreadyPresent(context: Context, name: String): Boolean = try {
        // Keep the installed signer and Android's restore path for hidden or retained packages.
        context.packageManager.getApplicationInfo(name, PackageManager.MATCH_UNINSTALLED_PACKAGES)
        true
    } catch (_: PackageManager.NameNotFoundException) {
        false
    }

    fun start(context: Context, name: String, fromClick: Boolean = false): Boolean {
        if (!FamilyLink.validManagedPackage(name) || name in GoogleSupervision.packages ||
            alreadyPresent(context, name)) return false
        val work = Work(name, fromClick)
        check(active == null) { "Une application est déjà en préparation." }
        val pending = ApkQueue(context).list().filter { it["status"] in setOf("pending", "installing") }
        require(pending.none { it["packageName"] == name }) { "Une demande est déjà en cours pour cette application." }
        check(pending.size < 8) { "Traitez les demandes en attente avant d’en ajouter d’autres." }
        active = work
        state = mapOf("name" to name, "phase" to "search")
        notifyChange(context)
        work.task = network.submit { prepare(context, work) }
        return true
    }

    fun dismiss(name: String) {
        if (state["name"] != name) return
        val work = active
        active = null
        work?.task?.cancel(true)
        state = emptyMap()
    }

    private fun allowed(context: Context, work: Work) =
        active === work && FamilyPolicy(context).guarded &&
            (!work.fromClick || PlayAttemptService.catalogConsent(context)) &&
            ScreenTime.allowedDuringTimeout(context) == null && !alreadyPresent(context, work.name)

    private fun prepare(context: Context, work: Work) {
        val name = work.name
        val temp = File(context.cacheDir, "fdroid-download.part")
        var error = "Le catalogue F-Droid n’a pas pu être vérifié. Réessaie avec une connexion stable."
        val submitted = try {
            check(allowed(context, work))
            val release = FdroidIndex(context).find(name)
            if (release == null) {
                error = "F-Droid ne propose pas de version compatible pour cette application."
                false
            } else {
                error = "Le fichier est trop volumineux ou l’espace disponible est insuffisant."
                check(release.packageName == name && release.size in 1..200L * 1024 * 1024 &&
                    context.cacheDir.usableSpace > 2 * release.size + 32L * 1024 * 1024)
                check(allowed(context, work))
                MainActivity.worker.execute {
                    if (active === work) {
                        state = mapOf("name" to name, "phase" to "download", "bytes" to release.size.toString())
                        notifyChange(context)
                    }
                }
                error = "Téléchargement F-Droid interrompu. Réessaie avec une connexion stable."
                temp.outputStream().buffered().use { output ->
                    repository.get("/repo/${release.apkName}", release.size, output)
                }
                error = "Impossible de vérifier ce fichier pour ce téléphone. Aucune demande envoyée."
                check(allowed(context, work))
                ApkQueue(context).submitFdroid(temp, release) { allowed(context, work) }
                true
            }
        } catch (_: Exception) {
            false
        } finally {
            temp.delete()
        }
        MainActivity.worker.execute {
            if (active === work) {
                active = null
                state = if (submitted) emptyMap() else mapOf("name" to name, "phase" to "error", "error" to error)
                notifyChange(context, when {
                    submitted -> "Application prête. En attente de l’accord du parent."
                    work.fromClick -> "Installation automatique indisponible. Ouvre Familly pour voir les options."
                    else -> null
                })
            }
            if (submitted) PlaySyncJob.refresh(context, immediate = true)
        }
    }
}
