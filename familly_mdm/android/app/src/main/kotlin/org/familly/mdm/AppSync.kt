package org.familly.mdm

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.net.Uri
import android.os.Build
import android.os.SystemClock
import android.util.Log
import java.io.File
import java.util.concurrent.Executors

/** Transfers run independently of parental commands. Coalesce package events
 * without losing a change that arrives halfway through a large transfer. */
internal object AppSync {
    private val worker = Executors.newSingleThreadExecutor()
    private var queued = false
    private var next = 0L

    @Synchronized
    fun refresh(context: Context, periodic: Boolean = false) {
        val now = SystemClock.elapsedRealtime()
        if (queued || periodic && now < next || !ScreenTime.managed(context)) return
        val app = context.applicationContext
        queued = true
        next = now + 60_000L
        worker.execute {
            synchronized(this) { queued = false }
            try {
                val remote = RemoteApprovals(app)
                if (remote.linked && remote.relay.configured && FamilyPolicy(app).enabled &&
                    !ManagedPlay.enabled(app) && !ScreenTimeService.configuring) {
                    AppTransfer(app, remote).sync()
                }
            } catch (e: Exception) {
                Log.w("FamillyMDM", "Synchronisation des applications différée (${e.javaClass.simpleName}).")
            }
        }
    }

    fun install(context: Context, command: RemoteInstall, link: FamilyLink, server: String) {
        val app = context.applicationContext
        worker.execute {
            runCatching { command.run(app, link, server) }.onFailure {
                Log.w("FamillyMDM", "Installation distante refusée (${it.javaClass.simpleName}).")
            }
        }
    }

    fun state(context: Context) = context.getSharedPreferences("app_sync", Context.MODE_PRIVATE)

    fun defer(context: Context, key: String, delay: Long) {
        state(context).edit().putLong(key, System.currentTimeMillis() + delay).apply()
    }
}

private class AppTransfer(private val context: Context, private val remote: RemoteApprovals) {
    private val relay = remote.relay
    private val server = relay.server
    private val link = remote.local()
    private val state = AppSync.state(context)
    private val policy = FamilyPolicy(context)
    private val play = StoreUpdateWindow(context)
    private val installer = ArchiveInstaller(context)
    private val queue = PlayRequests(context)
    private val packages = context.packageManager.packageInstaller
    private val temp = File(context.cacheDir, "app-sync")
    private lateinit var group: AppCatalogs

    private fun paired() = remote.linked && remote.local().channel == link.channel &&
        relay.configured && relay.server == server && policy.enabled && ScreenTime.managed(context) &&
        !ScreenTimeService.configuring && !ManagedPlay.enabled(context)

    private fun allowed(name: String) = paired() &&
        syncPermitted(name, group.allowed, ScreenTime.transferApps(context, group.profile),
            state.getStringSet("blocked", emptySet()).orEmpty()) && queue.allowsSync(name)

    private fun client(source: String, app: CatalogApp) = ApkArchiveClient(
        server, link, group.archiveKey(source, app), relay, app.installedAt)

    fun sync() {
        temp.deleteRecursively()
        val index = relay.appCatalogs(link, server) ?: return
        if (!paired()) return
        val revision = "version:${index.family}"
        check(index.version >= state.getLong(revision, 0))
        check(state.edit().putLong(revision, index.version).commit())
        val catalogs = index.directory?.children?.map { child ->
            val catalog = checkNotNull(relay.appCatalogs(link, server, profile = child.id))
            check(catalog.family == index.family && catalog.version == index.version &&
                catalog.allowed == child.appPolicy)
            catalog
        } ?: listOf(index)
        // Changing the active child never retires another child's archives.
        ArchiveSync.changeGroup(context, catalogs.map { it.scope }.sorted().joinToString(":"))

        // Recover only our interrupted, uncommitted restores. Familly updates
        // and installs being handled by other stores own separate sessions.
        for (session in packages.mySessions) {
            if (session.appPackageName?.let(::syncablePackage) == true &&
                !session.isCommitted && !session.isActive) {
                runCatching { packages.abandonSession(session.sessionId) }
            }
        }
        val installed = context.packageManager.getInstalledPackages(0)
        val present = installed.mapTo(mutableSetOf()) { it.packageName }
        val userApps = installed.mapNotNullTo(mutableSetOf()) { pkg ->
            val app = pkg.applicationInfo ?: return@mapNotNullTo null
            pkg.packageName.takeIf { syncablePackage(it) && !GoogleSupervision.system(app.flags) &&
                app.enabled && !app.isResourceOverlay && play.installedFromPlay(it) }
        }
        // Never pick an arbitrary signer when two profiles share a package name.
        val conflicts = catalogs.flatMap { it.entries.values.flatten() }.groupBy { it.name }
            .filterValues { entries -> entries.distinctBy { it.signer }.size > 1 }.keys
        for (catalog in catalogs) {
            group = catalog
            restoreMissing(present, conflicts)
            publish(userApps)
        }
    }

    private fun restoreMissing(present: Set<String>, conflicts: Set<String>) {
        for ((source, app) in group.candidates()) {
            if (app.name in present || app.name in conflicts || !allowed(app.name)) continue
            val archive = client(source, app)
            val retry = "retry:${archive.endpoint.slot}:${app.version}"
            if (System.currentTimeMillis() < state.getLong(retry, 0)) continue
            try {
                restore(source, app, archive, retry)
            } catch (e: Exception) {
                AppSync.defer(context, retry, if (e is IllegalArgumentException) 6 * 3600_000L else 120_000L)
                Log.w("FamillyMDM", "Installation différée (${e.javaClass.simpleName}).")
            } finally {
                temp.deleteRecursively()
            }
        }
    }

    private fun restore(source: String, app: CatalogApp, archive: ApkArchiveClient, retry: String) {
        val name = app.name
        if (installer.installed(name) != null || packages.mySessions.any { it.appPackageName == name }) return
        val info = archive.latest() ?: return
        require(app.matches(info))
        check(context.cacheDir.usableSpace > 2 * info.size + 32 * 1024 * 1024)
        val release = archive.download(info, temp) { allowed(name) }
        // A parent may have reassigned a tablet or the source may have
        // withdrawn a package during the download.
        val current = relay.appCatalogs(link, server, profile = group.profile) ?: return
        if (current.grant != group.grant || current.entries[source]?.contains(app) != true ||
            archive.latest() != info) return
        val result = Intent(context, AppSyncResultReceiver::class.java)
            .setData(Uri.fromParts("package", name, null)).putExtra("retry", retry)
        val mutable = if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
        val callback = PendingIntent.getBroadcast(context, 0, result,
            mutable or PendingIntent.FLAG_ONE_SHOT or PendingIntent.FLAG_UPDATE_CURRENT)
        AppSync.defer(context, retry, 120_000L)
        installer.install(release, callback.intentSender) { allowed(name) }
    }

    private fun publish(userApps: Set<String>) {
        val original = group.entries[group.member].orEmpty().associateBy { it.name }
        val published = original.toMutableMap()
        fun save() {
            check(paired())
            relay.appCatalogs(link, server, group.publish(published.values), group.profile)
        }
        // An unavailable or uninstalled app is withdrawn before any new upload.
        val releases = userApps.mapNotNull { name ->
            if (!allowed(name)) null else runCatching { installer.installed(name) }.getOrNull()
        }.associateBy { it.name }
        if (published.keys.retainAll(releases.keys)) save()
        for ((name, release) in releases.toSortedMap()) {
            val retry = "upload:${group.scope}:$name:${release.version}"
            if (state.getLong(retry, 0) > System.currentTimeMillis()) continue
            try {
                val app = release.entry()
                if (original[name] == app && state.getLong("verify:${group.scope}:$name", 0) > System.currentTimeMillis()) continue
                val archive = client(group.member, app)
                ArchiveSync.track(context, name, archive.endpoint) {
                    check(paired())
                    relay.authorization(server, link.relayCredential)
                }
                val existing = archive.latest()
                if (existing == null || existing.version < app.version) {
                    val uploaded = archive.upload(release) {
                        allowed(name) && play.installedFromPlay(name) && installer.installed(name) == release
                    }
                    if (!uploaded) continue
                } else require(app.matches(existing))
                if (!allowed(name) || installer.installed(name) != release) continue
                if (published.put(name, app) != app) save()
                AppSync.defer(context, "verify:${group.scope}:$name", 24 * 3600_000L)
            } catch (e: Exception) {
                // In particular, avoid repeatedly sending large transfers to a full relay.
                AppSync.defer(context, retry, if (e is IllegalArgumentException) 6 * 3600_000L else 15 * 60_000L)
                Log.w("FamillyMDM", "Sauvegarde différée (${e.javaClass.simpleName}).")
            }
        }
    }
}

class AppSyncResultReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val name = intent.data?.schemeSpecificPart ?: return
        val retry = intent.getStringExtra("retry") ?: return
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        if (status != PackageInstaller.STATUS_SUCCESS) {
            // No foreground prompts. Leave the Play listing available as a fallback.
            AppSync.defer(context, retry, 6 * 3600_000L)
            if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) {
                val id = intent.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, -1)
                runCatching { context.packageManager.packageInstaller.abandonSession(id) }
            }
            return
        }
        AppSync.state(context).edit().remove(retry).apply()
        if (retry.startsWith("parent:")) {
            ArchiveSync.refresh()
            return
        }
        val queue = PlayRequests(context)
        val row = queue.list().firstOrNull { it["packageName"] == name }
        if (row?.get("status") == "approved") {
            queue.transition(row["id"] as String, "approved", "installed", "Installée depuis un autre appareil.")
        }
        ArchiveSync.refresh()
    }
}
