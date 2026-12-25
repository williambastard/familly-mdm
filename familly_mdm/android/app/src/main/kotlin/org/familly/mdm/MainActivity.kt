package org.familly.mdm

import android.content.Intent
import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private companion object {
        val worker = Executors.newSingleThreadExecutor()
        const val PICK_APK = 51
    }

    private val auth by lazy { AdminAuth(applicationContext) }
    private val policy by lazy { FamilyPolicy(applicationContext) }
    private val queue by lazy { ApkQueue(applicationContext) }
    private val remote by lazy { RemoteApprovals(applicationContext) }
    private val installer by lazy { ApprovedInstaller(applicationContext) }
    private val config by lazy { getSharedPreferences("device", MODE_PRIVATE) }
    private val parent get() = !policy.owner && config.getBoolean("parent", false)
    private var picker: MethodChannel.Result? = null
    @Volatile private var generation = 0

    override fun onCreate(savedInstanceState: Bundle?) {
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        super.onCreate(savedInstanceState)
        worker.execute {
            if (policy.owner) runCatching { policy.restore() }
            runCatching { installer.recover() }
        }
    }

    override fun onPause() {
        generation++
        auth.lock()
        super.onPause()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "org.familly.mdm/control")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "pick" -> pick(result)
                    "lock" -> {
                        generation++
                        auth.lock()
                        result.success(null)
                    }
                    else -> {
                        val started = generation
                        run(result) {
                            check(started == generation) { "Session interrompue." }
                            val response = handle(call)
                            if (generation != started) {
                                auth.lock()
                                error("Session interrompue.")
                            }
                            response
                        }
                    }
                }
            }
    }

    private fun run(result: MethodChannel.Result, block: () -> Any?) {
        worker.execute {
            try {
                val value = block()
                runOnUiThread { result.success(if (value is Unit) null else value) }
            } catch (e: Exception) {
                val message = when (e) {
                    is IllegalStateException, is IllegalArgumentException -> e.message
                    is SecurityException -> if (e.message == "Mot de passe incorrect.") e.message
                        else "Android a refusé cette opération."
                    else -> null
                }
                runOnUiThread { result.error("mdm", message ?: "Opération impossible. Vérifiez la configuration.", null) }
            }
        }
    }

    private fun pick(result: MethodChannel.Result) {
        if (picker != null || !auth.configured || parent) {
            result.error("mdm", "Import indisponible.", null)
            return
        }
        picker = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType("application/vnd.android.package-archive")
        try {
            startActivityForResult(intent, PICK_APK)
        } catch (_: Exception) {
            picker = null
            result.error("mdm", "Aucun sélecteur de fichiers disponible.", null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != PICK_APK) return
        val result = picker ?: return
        picker = null
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null) result.success(false)
        else run(result) {
            queue.submit(uri)
            true
        }
    }

    private fun snapshot(): Map<String, Any> {
        val admin = auth.unlocked
        return mapOf(
            "configured" to auth.configured, "admin" to admin, "parent" to parent,
            "owner" to policy.owner, "guarded" to policy.guarded, "debug" to policy.debug,
            "managedUpdates" to (policy.owner && !policy.debug && BuildConfig.UPDATE_ORIGIN.isNotEmpty()),
            "appVersion" to "${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})",
            "linked" to remote.linked, "relay" to remote.relay.configured,
            "server" to if (admin) remote.relay.server else "",
            "children" to if (admin && parent) remote.children() else emptyList<Any>(),
            "requests" to when {
                !auth.configured -> emptyList()
                !parent -> queue.list()
                admin -> remote.inbox()
                else -> emptyList()
            }
        )
    }

    private fun handle(call: MethodCall): Any {
        fun string(key: String) = requireNotNull(call.argument<String>(key))
        fun bool(key: String) = requireNotNull(call.argument<Boolean>(key))
        when (call.method) {
            "state" -> return snapshot()
            "create" -> {
                auth.create(string("password"))
                check(config.edit().putBoolean("parent", !policy.owner && bool("parent")).commit())
                if (callingActivity?.className == PolicyComplianceActivity::class.java.name) {
                    runOnUiThread { finish() }
                }
                return Unit
            }
            "unlock" -> return auth.unlock(string("password"))
        }
        check(auth.configured) { "Créez un compte administrateur." }
        if (!parent) {
            when (call.method) {
                "request" -> return remote.request(string("id"))
                "applyAnswer" -> return remote.receiveAnswer(string("token").trim())
                "sync" -> return remote.syncChild()
            }
        }
        // No Flutter state, caller-supplied role or Intent can grant an admin session.
        auth.requireUnlocked()
        when (call.method) {
            "change" -> return auth.changePassword(string("current"), string("password"))
            "relay" -> return remote.relay.configure(string("server"), string("token"))
            "remove" -> return remote.remove(string("channel"))
        }
        if (parent) {
            return when (call.method) {
                "sync" -> remote.syncParent()
                "addChild" -> remote.addChild(string("name"), string("code"))
                "import" -> remote.receiveRequest(string("token").trim())
                "respond" -> remote.respond(string("channel"), string("id"), bool("approve"))
                else -> error("Action indisponible sur le téléphone du parent.")
            }
        }
        return when (call.method) {
            "pairCode" -> remote.pairCode()
            "decide" -> installer.decide(string("id"), bool("approve"))
            "protection" -> policy.setProtection(bool("active"))
            "apps" -> policy.apps()
            "suspend" -> policy.suspendApp(string("packageName"), bool("blocked"))
            "clear" -> queue.clearHistory()
            else -> error("Action inconnue.")
        }
    }
}
