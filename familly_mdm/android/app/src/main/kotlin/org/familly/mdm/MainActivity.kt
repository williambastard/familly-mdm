package org.familly.mdm

import android.Manifest
import android.accounts.AccountManager
import android.app.KeyguardManager
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.hardware.biometrics.BiometricManager.Authenticators
import android.hardware.biometrics.BiometricPrompt
import android.media.projection.MediaProjectionManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.CancellationSignal
import android.os.UserManager
import android.provider.Settings
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executor
import java.util.concurrent.Executors

// Child requests and the local pairing key cannot be managed from the parent dashboard.
internal fun checkParentMode(owner: Boolean, linked: Boolean, requests: List<Map<String, Any>>) {
    check(!owner) { "Ce téléphone est entièrement géré et doit rester en mode Enfant." }
    check(requests.none { it["status"] == "pending" || it["status"] == "installing" }) {
        "Terminez les demandes en cours avant de changer de rôle."
    }
    check(!linked) { "Dans Réglages, révoquez d’abord le code d’association de ce téléphone." }
}

// The family QR is scanned before creating an account, or from the unlocked
// settings of either role. Push permission still requires an unlocked parent.
internal fun canRequestPermission(
    permission: String, configured: Boolean, unlocked: Boolean, parent: Boolean,
): Boolean = when (permission) {
    Manifest.permission.CAMERA -> !configured || unlocked
    Manifest.permission.POST_NOTIFICATIONS -> parent && unlocked
    else -> false
}

class MainActivity : FlutterActivity() {
    companion object {
        internal val worker = Executors.newSingleThreadExecutor()
        internal val updateWorker = Executors.newSingleThreadExecutor()
        private val viewerWorker = Executors.newSingleThreadExecutor()
        // One independent long poll per paired child, outside the serial policy worker.
        private val subscriptionWorker = Executors.newFixedThreadPool(10)
        private const val PARENT_PERMISSION = 52
        private const val SHARE_NOTIFICATION = 53
        private const val SHARE_SCREEN = 54
        private const val CALL_FILTER = 55
        @Volatile internal var foreground: MainActivity? = null
            private set
    }

    private lateinit var control: MethodChannel
    private var reading: ReadingListener? = null
    private val auth: AdminAuth by lazy { AdminAuth(applicationContext) { parent } }
    internal val parentSession get() = auth.unlocked
    @Volatile private var parentLogin = false
    @Volatile private var focused = false
    // The password form can pause usage, but never grants administrator rights.
    internal val enteringParentPassword get() = focused && parentLogin
    private val policy by lazy { FamilyPolicy(applicationContext) }
    private val queue by lazy { PlayRequests(applicationContext) }
    private val remote by lazy { RemoteApprovals(applicationContext) }
    private val family by lazy { FamilyStorage(applicationContext) }
    private val consoleFamily by lazy { FamilyStorage.parentConsole(applicationContext) }
    private val consoleRemote by lazy { RemoteApprovals(applicationContext, console = true) }
    private val decisions by lazy { PlayDecisions(applicationContext) }
    private val config by lazy { getSharedPreferences("device", MODE_PRIVATE) }
    private val parent get() = !policy.owner && auth.configured && config.getBoolean("parent", false)
    private val provisioning get() = callingActivity == ComponentName(this, PolicyComplianceActivity::class.java)
    private object FinishProvisioning

    private class ShareRequest(val result: MethodChannel.Result, val untilLock: Boolean, val inviteId: String?)
    private var shareRequest: ShareRequest? = null
    private var awaitingConsent = false
    @Volatile private var sharedPlay = ""
    private class AppPermission(val permission: String, val result: MethodChannel.Result, val child: Boolean) {
        var expectingPause = true
        var granted: Boolean? = null
    }
    private var permissionRequest: AppPermission? = null
    private val deviceSecure get() = getSystemService(KeyguardManager::class.java).isDeviceSecure
    private val deviceUnlock get() = config.getBoolean("deviceUnlock", false)
    private class DevicePrompt(val reply: MethodChannel.Result) {
        val signal = CancellationSignal()
        var verified = false
    }
    private var devicePrompt: DevicePrompt? = null
    @Volatile private var generation = 0

    override fun onCreate(savedInstanceState: Bundle?) {
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) readPlayShare(intent)
        worker.execute {
            if (BuildConfig.PARENT_ONLY) {
                ManagedUpdateJob.configure(applicationContext)
            } else {
                runCatching { policy.restore() }
                runCatching { ArchiveSync.recover(applicationContext) }
            }
        }
    }

    // Exported intents are proposals only. Never submit or open a URL on receipt.
    private fun readPlayShare(intent: Intent) {
        sharedPlay = if (!BuildConfig.PARENT_ONLY && intent.action == Intent.ACTION_SEND &&
            intent.type == "text/plain" && intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY == 0) {
            PlayStore.packageFromLink(intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString().orEmpty()).orEmpty()
        } else ""
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (intent.action == Intent.ACTION_SEND) {
            readPlayShare(intent)
            requestsChanged()
        }
        if (parent && intent.getStringExtra("kind") == "install_request" && ::control.isInitialized) {
            control.invokeMethod("openRequests", null)
        }
    }

    internal fun requestsChanged() {
        if (::control.isInitialized) control.invokeMethod("requestsChanged", null)
    }

    override fun onResume() {
        super.onResume()
        foreground = this
        devicePrompt?.takeIf { it.verified }?.let { completeDevicePrompt(it, true) }
        ScreenTimeService.endConfiguration()
        // Returning from Play ends the global permission, even if the child cancelled.
        runCatching { policy.closeApprovedPlay() }
        permissionRequest?.granted?.let { finishPermission(it) }
        if (awaitingConsent) askScreenConsent()
        ScreenTimeService.refresh(this)
        worker.execute {
            if (!parent && !policy.owner && auth.configured) PlaySyncJob.refresh(applicationContext)
        }
        ExerciseUpdates.refreshIfDue(this)
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        focused = hasFocus
        if (parentLogin && foreground === this) ScreenTimeService.accessChanged(this)
    }

    override fun onPause() {
        reading?.stop()
        if (foreground === this) foreground = null
        val resumeMeter = auth.unlocked || parentLogin
        val request = permissionRequest
        // A parent session stays open in the background. A child's administrator
        // session only survives our own permission prompt.
        if (request != null && request.expectingPause && permissionAllowed(request.permission, request.child)) {
            request.expectingPause = false
        } else if (auth.parentRemaining() == 0L && devicePrompt == null) {
            lockSession()
        }
        super.onPause()
        if (resumeMeter) ScreenTimeService.refresh(this)
    }

    override fun onStop() {
        if (permissionRequest != null && auth.parentRemaining() == 0L) lockSession()
        super.onStop()
    }

    override fun onDestroy() {
        reading?.close()
        reading = null
        lockSession()
        super.onDestroy()
    }

    private fun lockSession() {
        generation++
        parentLogin = false
        auth.lock()
        devicePrompt?.let {
            completeDevicePrompt(it, false)
            it.signal.cancel()
        }
        finishPermission(false)
    }

    private fun completeDevicePrompt(prompt: DevicePrompt, success: Boolean) {
        if (devicePrompt !== prompt) return
        devicePrompt = null
        prompt.reply.success(success && foreground === this && auth.parentRemaining() != 0L)
    }

    @Suppress("DEPRECATION")
    private fun unlockWithDevice(result: MethodChannel.Result) {
        if (foreground !== this || !parent || !deviceUnlock || !deviceSecure ||
            auth.unlocked || devicePrompt != null) {
            result.success(false)
            return
        }
        val prompt = DevicePrompt(result)
        devicePrompt = prompt
        try {
            val builder = BiometricPrompt.Builder(this).setTitle("Déverrouiller ${applicationInfo.loadLabel(packageManager)}")
            if (Build.VERSION.SDK_INT >= 30) {
                builder.setAllowedAuthenticators(Authenticators.BIOMETRIC_STRONG or Authenticators.DEVICE_CREDENTIAL)
            } else {
                builder.setDeviceCredentialAllowed(true)
            }
            builder.build().authenticate(prompt.signal, mainExecutor, object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) {
                    if (devicePrompt !== prompt) return
                    try {
                        auth.unlockWithDevice(deviceUnlock && deviceSecure)
                    } catch (_: IllegalStateException) {
                        completeDevicePrompt(prompt, false)
                        return
                    }
                    // The system PIN screen can return its result just before onResume.
                    prompt.verified = true
                    if (foreground === this@MainActivity) completeDevicePrompt(prompt, true)
                }

                override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                    completeDevicePrompt(prompt, false)
                }
            })
        } catch (_: RuntimeException) {
            completeDevicePrompt(prompt, false)
        }
    }

    internal fun timeChanged() {
        reading?.checkTurn()
        if (::control.isInitialized) {
            control.invokeMethod("timeChanged", ScreenTime.snapshot(this, auth.unlocked))
        }
    }

    internal fun uninstallFinished(success: Boolean) {
        if (::control.isInitialized && auth.unlocked && !parent) {
            control.invokeMethod("uninstallFinished", success)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        control = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "org.familly.mdm/control")
        if (!BuildConfig.PARENT_ONLY) {
            reading = ReadingListener(this, flutterEngine.dartExecutor.binaryMessenger) { result ->
                requestAppPermission(Manifest.permission.RECORD_AUDIO, result, child = true)
            }
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "org.familly.mdm/parent")
                .setMethodCallHandler(::parentConsole)
        }
        control.setMethodCallHandler { call, result ->
            when (call.method) {
                "unlockDevice" -> unlockWithDevice(result)
                "parentLogin" -> {
                    val visible = call.arguments == true && foreground === this && !auth.unlocked && ScreenTime.managed(this)
                    if (visible != parentLogin) {
                        parentLogin = visible
                        ScreenTimeService.accessChanged(this)
                    }
                    result.success(null)
                }
                "unlockProfile" -> {
                    val started = generation
                    run(result) {
                        ScreenTime.unlockProfile(this, requireNotNull(call.argument<String>("pin"))) {
                            started == generation
                        }
                    }
                }
                "closeProfile" -> {
                    ScreenTime.endProfile(this)
                    result.success(null)
                }
                "parentActivity", "parentRemaining" -> result.success(
                    auth.parentRemaining(call.method == "parentActivity" && foreground === this)
                )
                "startScreenShare" -> requestScreenShare(result, call.argument<Boolean>("untilLock") == true,
                    call.argument<String>("inviteId"))
                "stopScreenShare" -> {
                    ScreenShareService.stop(this)
                    result.success(null)
                }
                "subscribe", "screenFrame", "screenReply" -> parentRead(call, result, console = false)
                "requestPairCamera" -> requestAppPermission(Manifest.permission.CAMERA, result)
                "requestPushPermission" -> requestAppPermission(Manifest.permission.POST_NOTIFICATIONS, result)
                "requestChildNotifications" ->
                    requestAppPermission(Manifest.permission.POST_NOTIFICATIONS, result, child = true)
                "requestChildMessageWindow" -> {
                    if (foreground !== this || policy.owner || parent || auth.unlocked ||
                        !auth.configured || !remote.linked) {
                        result.error("mdm", "Mode Enfant requis.", null)
                    } else try {
                        val settings = Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:$packageName"))
                        startActivity(systemActivity(settings) ?: systemSettings(Settings.ACTION_MANAGE_OVERLAY_PERMISSION))
                        result.success(null)
                    } catch (_: RuntimeException) {
                        result.error("mdm", "Affichage par-dessus les applications indisponible.", null)
                    }
                }
                "openPlay" -> {
                    val name = call.argument<String>("packageName").orEmpty()
                    if (foreground !== this || !auth.unlocked || !PlayStore.validPackage(name)) {
                        result.error("mdm", "Fiche indisponible.", null)
                    } else {
                        val view = Intent(Intent.ACTION_VIEW,
                            Uri.parse("https://play.google.com/store/apps/details?id=$name"))
                        try {
                            val playAvailable = view.setPackage(PlayStore.STORE)
                                .resolveActivity(packageManager) != null
                            if (!playAvailable) view.setPackage(null)
                            startActivity(view)
                            result.success(null)
                        } catch (_: RuntimeException) {
                            result.error("mdm", "Impossible d’ouvrir Google Play.", null)
                        }
                    }
                }
                "configureDevice", "connectGoogleChild", "playClicks", "callFilter",
                "requestResetPermission" -> openSettings(call, result)
                "emergency" -> emergency(result)
                "refreshCatalog", "checkAppUpdate", "forceAppUpdate" -> {
                    // A slow connection must not block calls or answers after leaving settings.
                    val started = generation
                    val catalog = call.method == "refreshCatalog"
                    run(result, if (catalog) ExerciseUpdates.worker else updateWorker) {
                        check(started == generation) { "Session indisponible." }
                        auth.requireUnlocked()
                        if (catalog) {
                            check(policy.owner) { "Téléphone non géré." }
                            ExerciseUpdates.checkForUpdates(applicationContext, manual = true)
                        } else if (call.method == "forceAppUpdate") {
                            check(policy.owner && policy.guarded) {
                                "Activez le contrôle des installations sur le téléphone géré."
                            }
                            ManagedUpdate(applicationContext).run(manual = true)
                        } else {
                            ManagedUpdate(applicationContext).checkForUpdate()
                        }
                    }
                }
                "lock" -> {
                    lockSession()
                    ScreenTimeService.endConfiguration()
                    ScreenTimeService.refresh(this)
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

    private fun requestScreenShare(result: MethodChannel.Result, untilLock: Boolean, inviteId: String?) {
        if (foreground !== this || shareRequest != null || ScreenShareService.active ||
            parent || auth.unlocked || !ScreenPublisher.eligible(this)) {
            result.error("mdm", "Partage indisponible. Vérifiez l’association et le relais familial.", null)
            return
        }
        if (inviteId != null && remote.pendingScreenInvite()?.id != inviteId) {
            result.error("mdm", "Cette demande de partage a expiré ou a été remplacée.", null)
            return
        }
        shareRequest = ShareRequest(result, untilLock, inviteId)
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            try {
                requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), SHARE_NOTIFICATION)
            } catch (_: RuntimeException) {
                failScreenShare("Active les notifications pour pouvoir arrêter le partage.")
            }
        } else {
            askScreenConsent()
        }
    }

    private fun failScreenShare(message: String) {
        awaitingConsent = false
        shareRequest?.inviteId?.let { runCatching { remote.answerScreenInvite(it, false) } }
        shareRequest?.result?.error("mdm", message, null)
        shareRequest = null
    }

    private fun askScreenConsent() {
        awaitingConsent = false
        if (shareRequest == null) return
        try {
            check(foreground === this && ScreenPublisher.eligible(this))
            val manager = getSystemService(MediaProjectionManager::class.java)
            startActivityForResult(manager.createScreenCaptureIntent(), SHARE_SCREEN)
        } catch (_: RuntimeException) {
            failScreenShare("Android n’a pas pu ouvrir le partage d’écran.")
        }
    }

    private fun permissionAllowed(permission: String, child: Boolean) =
        if (child) auth.configured && !auth.unlocked && !parent && when (permission) {
            Manifest.permission.RECORD_AUDIO -> ScreenTime.reading(this) != null
            Manifest.permission.POST_NOTIFICATIONS -> remote.linked && ScreenTime.allowedDuringTimeout(this) == null
            else -> false
        } else canRequestPermission(permission, auth.configured, auth.unlocked, parent)

    private fun requestAppPermission(permission: String, result: MethodChannel.Result, child: Boolean = false) {
        if (foreground !== this || !permissionAllowed(permission, child) || permissionRequest != null) {
            result.success(false)
            return
        }
        if ((permission == Manifest.permission.POST_NOTIFICATIONS && Build.VERSION.SDK_INT < 33) ||
            checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED) {
            result.success(!child || permission != Manifest.permission.POST_NOTIFICATIONS || ChildAlerts.enabled(this))
            return
        }
        permissionRequest = AppPermission(permission, result, child)
        try {
            if (child && permission == Manifest.permission.RECORD_AUDIO) {
                // Android launches this activity inside our locked task, even
                // though recognition itself runs entirely inside Familly.
                val intent = Intent("android.content.pm.action.REQUEST_PERMISSIONS")
                val controller = checkNotNull(systemActivity(intent)?.component)
                ScreenTimeService.beginReadingPrompt(this, controller)
            }
            requestPermissions(arrayOf(permission), PARENT_PERMISSION)
        } catch (_: RuntimeException) {
            finishPermission(false)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int, permissions: Array<out String>, grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == SHARE_NOTIFICATION) {
            if (grantResults.singleOrNull() != PackageManager.PERMISSION_GRANTED) {
                failScreenShare("Active les notifications pour pouvoir arrêter le partage.")
            } else if (foreground === this) askScreenConsent() else awaitingConsent = true
            return
        }
        if (requestCode != PARENT_PERMISSION) return
        val request = permissionRequest ?: return
        val granted = permissions.singleOrNull() == request.permission &&
            grantResults.singleOrNull() == PackageManager.PERMISSION_GRANTED
        // Android may deliver the result before onResume. Wait until the activity is active.
        if (foreground === this) finishPermission(granted) else request.granted = granted
    }

    private fun finishPermission(granted: Boolean) {
        val request = permissionRequest ?: return
        permissionRequest = null
        if (request.child && request.permission == Manifest.permission.RECORD_AUDIO) {
            ScreenTimeService.endReadingPrompt()
        }
        request.result.success(granted && foreground === this && permissionAllowed(request.permission, request.child) &&
            checkSelfPermission(request.permission) == PackageManager.PERMISSION_GRANTED)
    }

    @Suppress("DEPRECATION")
    private fun systemActivity(intent: Intent): Intent? {
        val flags = PackageManager.MATCH_SYSTEM_ONLY or PackageManager.MATCH_DEFAULT_ONLY
        val target = packageManager.queryIntentActivities(intent, flags)
            .map { it.activityInfo }
            .firstOrNull {
                it.exported && (it.permission.isNullOrEmpty() ||
                    checkSelfPermission(it.permission) == PackageManager.PERMISSION_GRANTED)
            } ?: return null
        return intent.setClassName(target.packageName, target.name)
    }

    private fun systemSettings(action: String): Intent =
        checkNotNull(systemActivity(Intent(action))) { "Paramètres Android indisponibles sur ce téléphone." }

    private fun googleSettings(step: GoogleSetupStep): Intent {
        return when (step) {
            GoogleSetupStep.SIGN_IN -> {
                check(!getSystemService(UserManager::class.java)
                    .hasUserRestriction(UserManager.DISALLOW_MODIFY_ACCOUNTS)) {
                    "Android interdit l’ajout de comptes. Vérifiez les restrictions du téléphone."
                }
                check(AccountManager.get(this).authenticatorTypes.any {
                    it.type == GoogleSupervision.ACCOUNT_TYPE && it.packageName == GoogleSupervision.SERVICES
                }) { "Connexion Google indisponible. Vérifiez les services Google Play dans Paramètres → Applications." }
                systemSettings(Settings.ACTION_ADD_ACCOUNT)
                    .putExtra(Settings.EXTRA_ACCOUNT_TYPES, arrayOf(GoogleSupervision.ACCOUNT_TYPE))
            }
            GoogleSetupStep.RESUME -> {
                // Some Android versions expose parental controls only through
                // Settings → Google. Do not start another add-account flow.
                systemActivity(Intent(GoogleSupervision.PARENTAL_CONTROLS)
                    .setPackage(GoogleSupervision.SERVICES))
                    ?: systemSettings(Settings.ACTION_SETTINGS)
            }
            GoogleSetupStep.UPDATE_SERVICES -> {
                val listing = Uri.parse("market://details?id=${GoogleSupervision.SERVICES}")
                checkNotNull(systemActivity(Intent(Intent.ACTION_VIEW, listing).setPackage(PlayStore.STORE))) {
                    "Impossible d’ouvrir les services Google Play dans le Play Store."
                }
            }
        }
    }

    private fun openSettings(call: MethodCall, result: MethodChannel.Result) {
        try {
            check(!BuildConfig.PARENT_ONLY && foreground === this && ScreenTime.managed(this)) { "Téléphone non géré." }
            auth.requireUnlocked()
            val settings = when (call.method) {
                "configureDevice" -> systemSettings(Settings.ACTION_SETTINGS)
                "requestResetPermission" -> checkNotNull(systemActivity(policy.requestResetPermission())) {
                    "Android ne propose pas cet écran. Redémarrez le téléphone puis rouvrez Familly."
                }
                "connectGoogleChild" -> {
                    val step = GoogleSetupStep.parse(call.argument<String>("step"))
                    ScreenTimeService.openConfiguration(this, googleSetup = true) {
                        startActivity(googleSettings(step))
                    }
                    lockSession()
                    result.success(null)
                    return
                }
                "callFilter" -> TimeoutCalls.filterIntent(this)
                "playClicks" -> {
                    val active = call.argument<Boolean>("active") == true
                    PlayAttemptService.consent(this, active)
                    if (active) systemSettings(Settings.ACTION_ACCESSIBILITY_SETTINGS) else null
                }
                else -> error("Réglage inconnu.")
            }
            if (settings != null) {
                ScreenTimeService.openConfiguration(this) {
                    if (call.method == "callFilter") startActivityForResult(settings, CALL_FILTER)
                    else startActivity(settings)
                }
                lockSession()
            }
            result.success(null)
        } catch (e: RuntimeException) {
            val message = (e as? IllegalStateException)?.message
            result.error("mdm", message ?: "Impossible d’ouvrir les paramètres Android.", null)
        }
    }

    // Keep emergency access independent from the relay worker.
    private fun emergency(result: MethodChannel.Result) {
        try {
            check(foreground === this && ScreenTime.managed(this)) { "Téléphone non géré." }
            checkNotNull(ScreenTime.allowedDuringTimeout(this)) { "Le temps a été renouvelé." }
            TimeoutCalls.emergency(this)
            result.success(null)
        } catch (e: Exception) {
            val message = if (e is IllegalStateException || e is IllegalArgumentException) e.message else null
            result.error("mdm", message ?: "Appel indisponible sur ce téléphone.", null)
        }
    }

    private fun run(result: MethodChannel.Result, executor: Executor = worker, block: () -> Any?) {
        executor.execute {
            try {
                val value = block()
                runOnUiThread {
                    // Acknowledge the final Flutter call before destroying its engine.
                    result.success(if (value is Unit || value === FinishProvisioning) null else value)
                    if (value === FinishProvisioning) finish()
                }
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

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == SHARE_SCREEN) {
            val request = shareRequest ?: return
            val result = request.result
            shareRequest = null
            if (resultCode != RESULT_OK || data == null) {
                request.inviteId?.let { runCatching { remote.answerScreenInvite(it, false) } }
                result.success(false)
                return
            }
            try {
                check(!parent && !auth.unlocked && ScreenPublisher.eligible(this)) { "Partage indisponible." }
                check(request.inviteId == null || request.inviteId == remote.pendingScreenInvite()?.id) {
                    "Cette demande de partage a expiré ou a été remplacée."
                }
                ScreenShareService.start(this, resultCode, data, request.untilLock)
                request.inviteId?.let { runCatching { remote.answerScreenInvite(it, true) } }
                result.success(true)
            } catch (e: RuntimeException) {
                request.inviteId?.let { runCatching { remote.answerScreenInvite(it, false) } }
                val message = (e as? IllegalStateException)?.message
                result.error("mdm", message ?: "Android a refusé le partage d’écran.", null)
            }
            return
        }
    }

    private fun verifyParent(started: Int, console: Boolean) {
        auth.requireUnlocked()
        check(foreground === this && started == generation && parent != console &&
            !config.getBoolean(FAMILY_SETUP_PENDING, false)) { "Session interrompue." }
    }

    private fun parentRead(call: MethodCall, result: MethodChannel.Result, console: Boolean) {
        val started = generation
        run(result, if (call.method == "screenFrame") viewerWorker else subscriptionWorker) {
            verifyParent(started, console)
            val source = if (console) consoleRemote else remote
            val channel = requireNotNull(call.argument<String>("channel"))
            val response = when (call.method) {
                "subscribe" -> source.subscribe(channel)
                "screenReply" -> source.screenReply(channel, requireNotNull(call.argument<String>("id")))
                else -> source.screenFrame(channel, call.argument<String>("previous"))
            }
            verifyParent(started, console)
            response
        }
    }

    // The device remains a child. Only the foreground password session may
    // use this separate parent account. Device unlock never grants access.
    private fun parentConsole(call: MethodCall, result: MethodChannel.Result) {
        if (call.method in setOf("subscribe", "screenReply", "screenFrame")) {
            return parentRead(call, result, console = true)
        }
        val started = generation
        run(result) {
            verifyParent(started, console = true)
            val value = when (call.method) {
                "state" -> mapOf(
                    "configured" to true, "admin" to true, "parent" to true, "parentOnly" to true,
                    "familySupported" to true, "familyConsoleAvailable" to true,
                    "adminRemainingMs" to auth.adminRemainingMs,
                    "relay" to consoleRemote.relay.configured, "server" to consoleRemote.relay.server,
                    "syncSeconds" to consoleRemote.syncSeconds, "children" to consoleRemote.children(),
                    "requests" to consoleRemote.inbox(),
                )
                "setParentAutoLock", "setDeviceUnlock", "enablePush", "disablePush",
                "switchToChild", "familySetupComplete" -> error("Réglage réservé au téléphone du parent.")
                "forgetConsole" -> {
                    consoleRemote.forgetConsole()
                    consoleFamily.write("")
                }
                else -> handleAdmin(call, consoleRemote, consoleFamily, parent = true, console = true)
            }
            verifyParent(started, console = true)
            value
        }
    }

    private fun snapshot(): Map<String, Any> {
        val admin = auth.unlocked
        val resetAccess = if (admin && !parent) policy.resetAccess else FactoryResetAccess.UNAVAILABLE
        val managedPlay = !parent && ManagedPlay.enabled(this)
        if (managedPlay && auth.configured) ManagedPlay.reconcile(this, queue)
        val updates = admin && ManagedUpdate.available(policy)
        return mapOf(
            "configured" to auth.configured, "admin" to admin, "parent" to parent,
            "parentIdleMs" to auth.parentRemaining(),
            "deviceUnlockAvailable" to (parent && deviceSecure),
            "deviceUnlock" to (parent && deviceUnlock),
            "familySupported" to true,
            "familyConsoleAvailable" to (admin && !parent && !BuildConfig.PARENT_ONLY),
            "adminRemainingMs" to auth.adminRemainingMs,
            "familyConsoleEnrolled" to (admin && !parent && consoleFamily.enrolled),
            "familySetupPending" to (auth.configured && config.getBoolean(FAMILY_SETUP_PENDING, false)),
            "owner" to policy.owner, "guarded" to policy.guarded, "debug" to policy.debug,
            "canFactoryReset" to (resetAccess == FactoryResetAccess.GRANTED),
            "canRequestResetPermission" to (resetAccess == FactoryResetAccess.NEEDS_PERMISSION),
            "deviceWarning" to if (admin && policy.owner) policy.deviceWarning() else "",
            "autoUpdates" to policy.automaticUpdates.allowed,
            "managedUpdates" to updates,
            "appUpdate" to if (updates) ManagedUpdate.snapshot(this) else emptyMap<String, Any>(),
            "appVersion" to "${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})",
            "linked" to remote.linked, "relay" to remote.relay.configured,
            "childNotifications" to (!parent && ChildAlerts.enabled(this)),
            "childMessageWindow" to (!parent && (policy.owner || Settings.canDrawOverlays(this))),
            "childNotices" to if (auth.configured && !parent && !admin) {
                runCatching { ChildNotices(this).list().map { it.row() } }.getOrDefault(emptyList())
            } else emptyList(),
            "syncSeconds" to remote.syncSeconds,
            "screenSharing" to ScreenShareService.active,
            "screenInvite" to if (!admin && !parent && !ScreenShareService.active)
                remote.pendingScreenInvite()?.id.orEmpty() else "",
            "screenUntilLock" to ScreenShareService.untilLock,
            "screenFailure" to ScreenShareService.failure.orEmpty(),
            "server" to if (admin) remote.relay.server else "",
            "pushEnabled" to (admin && parent && remote.push.enabled),
            "pushStatus" to if (admin && parent) remote.push.status else "",
            "parentOnly" to BuildConfig.PARENT_ONLY,
            "managedPlay" to managedPlay,
            "playClicks" to (admin && policy.owner && PlayAttemptService.enabled(this)),
            "playConsent" to (admin && policy.owner && PlayAttemptService.consented(this)),
            "playShare" to if (auth.configured && !admin && !parent && (policy.guarded || !policy.owner))
                sharedPlay else "",
            "directPlay" to (!admin && !parent && policy.guarded && PlayAttemptService.enabled(this)),
            "time" to if (auth.configured && policy.owner) ScreenTime.snapshot(this, admin) else emptyMap<String, Any>(),
            "catalog" to if (admin && policy.owner) ExerciseUpdates.snapshot(this) else emptyMap<String, Any>(),
            "cleanup" to if (admin && policy.owner) InitialCleanup(applicationContext).summary() else "",
            "children" to if (admin && parent) remote.children() else emptyList<Any>(),
            "requests" to when {
                !auth.configured -> emptyList()
                !parent -> ApprovedPlay.history(this, queue.list(), admin)
                admin -> remote.inbox()
                else -> emptyList()
            }
        )
    }

    private fun saveRole(asParent: Boolean, deferFinish: Boolean = false) {
        check(asParent || !BuildConfig.PARENT_ONLY) { "Familly Parent est réservé au téléphone du parent." }
        check(!family.enrolled) { "Quittez la famille avant de changer de mode." }
        if (asParent) checkParentMode(policy.owner, remote.linked, queue.list())
        // Persist the setup stage alongside the role, before the account becomes usable.
        check(config.edit().putBoolean("parent", asParent).remove("deviceUnlock").remove("parentAutoLock")
            .putBoolean(FAMILY_SETUP_PENDING, deferFinish).commit()) {
            "Impossible d’enregistrer le rôle de ce téléphone."
        }
    }

    private fun handle(call: MethodCall): Any? {
        fun string(key: String) = requireNotNull(call.argument<String>(key))
        fun bool(key: String) = requireNotNull(call.argument<Boolean>(key))
        when (call.method) {
            "state" -> return snapshot()
            "create" -> {
                val asParent = bool("parent")
                val deferred = provisioning && call.argument<Boolean>("deferFinish") == true
                auth.create(string("password")) { saveRole(asParent, deferred) }
                ScreenTimeService.refresh(this)
                ExerciseUpdates.refreshIfDue(this)
                if (policy.owner && call.argument<Boolean>("cleanup") != false) {
                    InitialCleanup(applicationContext).run()
                }
                return if (provisioning && !deferred) FinishProvisioning else Unit
            }
            "unlock" -> {
                if (ScreenShareService.active) ScreenShareService.stop(this)
                auth.unlock(string("password"))
                parentLogin = false
                ScreenTime.endProfile(this)
                ScreenTimeService.refresh(this)
                return Unit
            }
        }
        check(auth.configured) { "Créez un compte administrateur." }
        if (!parent) {
            if (call.method == "declineScreenInvite") {
                check(foreground === this && !auth.unlocked && shareRequest == null)
                remote.answerScreenInvite(string("id"), false)
                return Unit
            }
            if (call.method == "readChildNotices") {
                check(foreground === this && !auth.unlocked)
                val notices = ChildNotices(this)
                notices.markRead(requireNotNull(call.argument<List<String>>("ids")))
                if (notices.list().none { !it.read }) ChildAlerts.clear(this)
                return Unit
            }
            if (call.method == "call") {
                check(foreground === this)
                val allowed = checkNotNull(ScreenTime.allowedDuringTimeout(this)) { "Le temps a été renouvelé." }
                return TimeoutCalls.place(this, string("number"), allowed)
            }
            if (call.method == "answerExercise") {
                check(foreground === this && !auth.unlocked)
                val message = ScreenTime.answer(
                    this, string("id"), call.argument<Int>("choice"), call.argument<String>("text"),
                    call.argument<Boolean>("skipReading") == true,
                )
                ScreenTimeService.refresh(this)
                return message
            }
            if (!auth.unlocked && ScreenTime.allowedDuringTimeout(this) != null) {
                error("Le temps d’écran est épuisé.")
            }
            when (call.method) {
                "openApprovedPlay" -> {
                    check(foreground === this && (!policy.owner || policy.enabled)) { "Fiche indisponible." }
                    ApprovedPlay.open(applicationContext, string("id"), admin = auth.unlocked)
                    return Unit
                }
                "consumePlayShare" -> {
                    if (sharedPlay == string("packageName")) sharedPlay = ""
                    return Unit
                }
                "browsePlay" -> {
                    check(!BuildConfig.PARENT_ONLY && !auth.unlocked && foreground === this &&
                        (policy.guarded || !policy.owner)) { "Google Play indisponible." }
                    val store = packageManager.getLaunchIntentForPackage(PlayStore.STORE)
                    check(store != null && !packageManager.isPackageSuspended(PlayStore.STORE)) {
                        "Le Play Store est indisponible sur ce téléphone."
                    }
                    startActivity(store)
                    return Unit
                }
                "requestPlay" -> {
                    val target = ManagedPlay.target(this)
                    val managed = target != null
                    check((policy.guarded || !policy.owner) && !auth.unlocked && foreground === this) {
                        "Demande indisponible. Vérifiez le contrôle des installations."
                    }
                    val name = string("packageName")
                    require(PlayStore.validPackage(name)) { "Choisis une application dans Google Play." }
                    if (managed) {
                        check(remote.linked && remote.relay.configured) {
                            "Un parent doit associer ce téléphone et configurer le relais familial."
                        }
                        check(call.argument<Boolean>("managedConsent") == true) {
                            "Confirme la demande d’autorisation."
                        }
                    }
                    queue.submitPlay(name, target)
                    PlaySyncJob.refresh(applicationContext)
                    return Unit
                }
                "request" -> return remote.request(string("id"))
                "applyAnswer" -> return remote.receiveAnswer(string("token").trim())
                "sync" -> {
                    if (ScreenTime.managed(this)) ScreenTime.refreshDirectory(this)
                    remote.syncChild()
                    return Unit
                }
            }
        }
        // No Flutter state, caller-supplied role or Intent can grant an admin session.
        auth.requireUnlocked()
        return handleAdmin(call, remote, family, parent, console = false)
    }

    private fun handleAdmin(call: MethodCall, remote: RemoteApprovals, family: FamilyStorage,
                            parent: Boolean, console: Boolean): Any? {
        fun string(key: String) = requireNotNull(call.argument<String>(key))
        fun bool(key: String) = requireNotNull(call.argument<Boolean>(key))
        when (call.method) {
            "factoryReset", "factoryResetChild" -> {
                val remoteTarget = call.method == "factoryResetChild"
                check(if (remoteTarget) parent else !parent && policy.canFactoryReset) {
                    "Réinitialisation indisponible sur ce téléphone."
                }
                auth.confirmFactoryReset(string("password"), string("confirmation"))
                check(foreground === this) { "Session interrompue." }
                return if (remoteTarget) remote.factoryResetChild(string("channel"), string("name"))
                else policy.factoryReset()
            }
            "familyVerifier" -> {
                val pin = string("pin")
                val salt = java.util.Base64.getDecoder().decode(string("salt"))
                require(parent && pin.matches(Regex("[0-9]{4,8}")) && salt.size == 16)
                val value = java.util.Base64.getEncoder().encodeToString(derivePassword(pin, salt))
                auth.requireUnlocked()
                return value
            }
            "familyRead" -> return family.read()
            "familySetupComplete" -> {
                if (!config.getBoolean(FAMILY_SETUP_PENDING, false)) return Unit
                check(!parent && family.enrolled && remote.linked && remote.relay.configured) {
                    "Terminez l’association à la famille avant de continuer."
                }
                check(config.edit().remove(FAMILY_SETUP_PENDING).commit()) {
                    "Impossible de terminer la configuration de la famille."
                }
                return if (provisioning) FinishProvisioning else Unit
            }
            "familyDevices" -> {
                if (!parent && call.argument<Boolean>("existingOnly") == true && !remote.linked) {
                    return emptyList<Map<String, String>>()
                }
                return remote.familyDevices(parent)
            }
            "familyWrite" -> {
                val json = string("json")
                val server = call.argument<String>("server")
                family.write(json) {
                    if (json.isNotEmpty() || server != null) remote.familyRelay(server, parent)
                }
                if (!parent) PlaySyncJob.refresh(applicationContext)
                return Unit
            }
            "setSyncSeconds" -> return remote.setSyncSeconds(requireNotNull(call.argument<Int>("seconds")))
            "change" -> {
                auth.changePassword(string("current"), string("password"))
                check(config.edit().remove("deviceUnlock").commit())
                return Unit
            }
            "relay" -> {
                val server = string("server")
                if (parent && !console && server.trim().trimEnd('/') != remote.relay.server) remote.push.disconnect()
                remote.relay.configure(server, string("token"))
                if (!parent) PlaySyncJob.refresh(applicationContext)
                return Unit
            }
            "remove" -> return remote.remove(string("channel"))
        }
        if (parent) {
            return when (call.method) {
                "familyApply" -> remote.familyApply(
                    call.argument<List<*>>("devices") ?: error("Appareils de la famille manquants."),
                    call.argument<List<*>>("removeChannels").orEmpty(),
                    call.argument<String>("server"),
                )
                "switchToChild" -> {
                    check(remote.children().isEmpty()) { "Retirez les téléphones associés avant de changer de mode." }
                    saveRole(false)
                    auth.refreshSessionPolicy()
                }
                "setParentAutoLock" -> {
                    check(config.edit().putBoolean("parentAutoLock", bool("enabled")).commit())
                    auth.refreshSessionPolicy()
                }
                "setDeviceUnlock" -> {
                    val enabled = bool("enabled")
                    check(!enabled || deviceSecure) { "Activez le verrouillage de votre téléphone." }
                    check(config.edit().putBoolean("deviceUnlock", enabled).commit())
                }
                "enablePush" -> remote.push.enable()
                "disablePush" -> remote.push.disable()
                "sync" -> remote.syncParent(call.argument<String>("channel"))
                "addChild" -> remote.addChild(string("name"), string("code"))
                "import" -> remote.receiveRequest(string("token").trim())
                "respond" -> remote.respond(string("channel"), string("id"), bool("approve"))
                "shareApproval" -> remote.shareApproval(string("channel"), string("from"), string("id"), bool("managed"))
                "managedPlayStatus" -> remote.managedPlayStatus(string("channel"), string("id"))
                "sendChildMessage" -> remote.sendChildMessage(string("channel"), string("text"))
                "inviteScreen" -> remote.inviteScreen(string("channel"))
                "setChildApp" -> remote.setChildApp(string("channel"), string("packageName"), bool("blocked"))
                "setChildUpdates" -> remote.setChildUpdates(string("channel"), bool("allowed"))
                "childMaintenance" -> remote.maintainChild(string("channel"), string("action"))
                "setChildAccess" -> remote.setChildAccess(
                    call.argument<List<String>>("channels") ?: error("Téléphones manquants."),
                    bool("blocked"), auth::requireUnlocked,
                )
                "installChildApp" -> remote.installChildApp(string("channel"), string("packageName"),
                    call.argument<String>("url"), call.argument<String>("sha256"))
                "uninstallChildApp" -> remote.uninstallChildApp(string("channel"), string("packageName"))
                "setChildProfiles" -> remote.setChildProfiles(string("channel"),
                    requireNotNull(call.argument<Map<String, Any>>("profiles")))
                "resetChildTime" -> remote.resetChildTime(string("channel"),
                    TimeReset(string("revision"), requireNotNull(call.argument<Int>("slot")), System.currentTimeMillis()))
                "setChildSettings" -> remote.setChildSettings(
                    call.argument<List<String>>("channels") ?: error("Téléphones manquants."),
                    call.argument<Map<String, Any>>("settings") ?: error("Réglages manquants."),
                )
                else -> error("Action indisponible sur le téléphone du parent.")
            }
        }
        return when (call.method) {
            "restoreAccess" -> remote.restoreAccess()
            "resetTime" -> ScreenTime.resetTime(this,
                TimeReset(string("revision"), requireNotNull(call.argument<Int>("slot")), System.currentTimeMillis()),
                local = true)
            "switchToParent" -> {
                saveRole(true)
                auth.refreshSessionPolicy()
            }
            "setProfiles" -> ScreenTime.setProfiles(this, string("revision"),
                requireNotNull(call.argument<List<*>>("children")), auth::requireUnlocked)
            "setTime" -> {
                ScreenTime.configure(this, TimeRules.fromSettings(call.arguments as Map<*, *>))
                ScreenTimeService.refresh(this)
            }
            "pairCode" -> remote.pairCode().also { PlaySyncJob.refresh(applicationContext) }
            "managedPlayBinding" -> {
                check(foreground === this && ManagedPlay.enabled(this) && remote.linked && !ScreenShareService.active) {
                    "Association indisponible. Vérifiez la gestion du téléphone et arrêtez le partage d’écran."
                }
                val link = remote.local()
                mapOf("channel" to link.channel, "approvalKey" to link.managedPlayKey)
            }
            "decide" -> {
                val id = string("id")
                check(queue.list().none { it["id"] == id && it["delivery"] == FamilyLink.MANAGED_PLAY }) {
                    "Cette demande doit être traitée sur le téléphone du parent."
                }
                val approve = bool("approve")
                check(!approve || policy.guarded) { "Autorisation locale indisponible sur cet appareil." }
                decisions.decide(id, approve)
            }
            "autoUpdates" -> {
                policy.setAutomaticUpdates(policy.automaticUpdates.next(bool("allowed")))
                ScreenTimeService.refresh(applicationContext)
            }
            "protection" -> {
                policy.setProtection(bool("active"))
                PlaySyncJob.refresh(applicationContext)
            }
            "apps" -> policy.apps()
            "suspend" -> policy.suspendApp(string("packageName"), bool("blocked"))
            "uninstallApp" -> policy.uninstallApp(string("packageName"))
            "clear" -> queue.clearHistory()
            else -> error("Action inconnue.")
        }
    }
}
