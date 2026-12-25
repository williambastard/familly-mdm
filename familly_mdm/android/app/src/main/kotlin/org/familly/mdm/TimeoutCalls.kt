package org.familly.mdm

import android.Manifest
import android.app.Activity
import android.app.admin.DevicePolicyManager
import android.app.role.RoleManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Bundle
import android.os.UserManager
import android.telecom.CallRedirectionService
import android.telecom.PhoneAccountHandle
import android.telecom.TelecomManager
import android.telephony.PhoneNumberUtils
import android.telephony.TelephonyManager

object TimeoutCalls {
    private val format = Regex("""(?:[0-9]{3,15}|\+[1-9][0-9]{2,14})""")

    // Only strip presentation separators. Never accept USSD, pauses, extensions or URI syntax.
    private fun canonical(value: String): String? =
        value.filterNot { it in " .-()\u00a0\u202f" }.takeIf(format::matches)

    fun normalize(numbers: List<String>): List<String> =
        numbers.filterNot(String::isBlank).map {
            requireNotNull(canonical(it)) {
                "Numéro invalide. Saisissez 3 à 15 chiffres, avec un + facultatif au début."
            }
        }.distinct()

    internal fun approvedNumber(number: String, allowed: List<String>): String {
        val target = canonical(number)
        require(target != null && target in allowed) { "Numéro non autorisé." }
        return target
    }

    // Telecom can send the E.164 equivalent of a national number. Never compare suffixes.
    internal fun permits(
        scheme: String?,
        number: String?,
        allowed: List<String>?,
        international: (String) -> String?,
    ): Boolean {
        if (allowed == null) return true
        if (scheme != "tel" || number == null) return false
        val target = canonical(number) ?: return false
        return target in allowed || target.startsWith('+') && allowed.any {
            !it.startsWith('+') && international(it) == target
        }
    }

    fun hasFilter(context: Context): Boolean = runCatching {
        val roles = context.getSystemService(RoleManager::class.java)
        roles.isRoleAvailable(RoleManager.ROLE_CALL_REDIRECTION) &&
            roles.isRoleHeld(RoleManager.ROLE_CALL_REDIRECTION)
    }.getOrDefault(false)

    fun requestFilter(activity: Activity) {
        val roles = activity.getSystemService(RoleManager::class.java)
        check(roles.isRoleAvailable(RoleManager.ROLE_CALL_REDIRECTION)) {
            "Ce téléphone ne propose pas la redirection des appels."
        }
        if (!hasFilter(activity)) {
            activity.startActivityForResult(roles.createRequestRoleIntent(RoleManager.ROLE_CALL_REDIRECTION), 52)
        }
    }

    // Without a redirection role we cannot filter "Add call" in the system in-call UI.
    // The Android restriction still permits emergency calls.
    fun enforce(context: Context, locked: Boolean) {
        val policy = context.getSystemService(DevicePolicyManager::class.java)
        if (!policy.isDeviceOwnerApp(context.packageName)) return
        val admin = ComponentName(context, FamilyAdminReceiver::class.java)
        val rule = UserManager.DISALLOW_OUTGOING_CALLS
        val block = locked && !hasFilter(context)
        if (policy.getUserRestrictions(admin).getBoolean(rule) == block) return
        if (block) policy.addUserRestriction(admin, rule) else policy.clearUserRestriction(admin, rule)
    }

    fun place(context: Context, number: String, allowed: List<String>) {
        val target = approvedNumber(number, allowed)
        val policy = context.getSystemService(DevicePolicyManager::class.java)
        check(policy.isDeviceOwnerApp(context.packageName) && hasFilter(context)) {
            "Un parent doit activer le filtrage des appels dans les réglages."
        }
        val telecom = checkNotNull(context.getSystemService(TelecomManager::class.java)) {
            "Ce téléphone ne prend pas en charge les appels."
        }
        val systemDialer = telecom.systemDialerPackage
        check(systemDialer != null && telecom.defaultDialerPackage == systemDialer) {
            "Sélectionnez l’application Téléphone préinstallée comme composeur par défaut."
        }
        check(!context.getSystemService(TelephonyManager::class.java).isEmergencyNumber(target)) {
            "Utilisez le bouton d’appel d’urgence."
        }
        if (context.checkSelfPermission(Manifest.permission.CALL_PHONE) != PackageManager.PERMISSION_GRANTED) {
            val admin = ComponentName(context, FamilyAdminReceiver::class.java)
            policy.setPermissionGrantState(admin, context.packageName, Manifest.permission.CALL_PHONE,
                DevicePolicyManager.PERMISSION_GRANT_STATE_GRANTED)
            // The grant is a blocking operation. The policy may have changed in the meantime.
            check(hasFilter(context) && target in ScreenTime.allowedDuringTimeout(context).orEmpty()) {
                "Les autorisations d’appel ont changé."
            }
        }
        if (context.checkSelfPermission(Manifest.permission.CALL_PHONE) != PackageManager.PERMISSION_GRANTED) {
            error("Android n’a pas autorisé les appels.")
        }
        check(MainActivity.foreground === context) { "Appel interrompu." }
        telecom.placeCall(Uri.fromParts("tel", target, null), Bundle())
    }

    @Suppress("DEPRECATION")
    private fun systemTarget(context: Context, intent: Intent): ComponentName? {
        val flags = PackageManager.MATCH_SYSTEM_ONLY or PackageManager.MATCH_DEFAULT_ONLY
        val result = context.packageManager.queryIntentActivities(intent, flags)
            .firstOrNull { it.activityInfo.exported }?.activityInfo ?: return null
        return ComponentName(result.packageName, result.name)
    }

    // The public SDK does not expose TelecomManager.createLaunchEmergencyDialerIntent.
    // Resolve only the system emergency UI, including its legacy action on Android 10.
    private fun emergencyIntent(context: Context): Intent? =
        listOf("android.intent.action.DIAL_EMERGENCY", "com.android.phone.EmergencyDialer.DIAL")
            .firstNotNullOfOrNull { action ->
                val intent = Intent(action)
                systemTarget(context, intent)?.let { intent.setComponent(it) }
            }

    fun systemPackages(context: Context): Array<String> {
        val response = Intent("android.intent.action.CALL_EMERGENCY", Uri.parse("tel:"))
        return listOfNotNull(
            context.getSystemService(TelecomManager::class.java)?.systemDialerPackage,
            emergencyIntent(context)?.component?.packageName,
            systemTarget(context, response)?.packageName,
        ).distinct().toTypedArray()
    }

    fun emergency(context: Context) {
        val intent = emergencyIntent(context)
        check(intent != null && runCatching {
            context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_EXCLUDE_FROM_RECENTS))
        }.isSuccess) {
            "Utilise le bouton d’urgence sur l’écran de verrouillage Android."
        }
    }
}

class TimeoutCallFilter : CallRedirectionService() {
    override fun onPlaceCall(handle: Uri, initialPhoneAccount: PhoneAccountHandle, allowInteractiveResponse: Boolean) {
        val allow = runCatching {
            val allowed = ScreenTime.allowedDuringTimeout(this) ?: return@runCatching true
            if (handle.fragment != null || !handle.isOpaque) return@runCatching false
            val country by lazy {
                val phone = getSystemService(TelephonyManager::class.java)
                phone.networkCountryIso.ifBlank { phone.simCountryIso }.uppercase()
            }
            TimeoutCalls.permits(handle.scheme, handle.schemeSpecificPart, allowed) {
                PhoneNumberUtils.formatNumberToE164(it, country)
            }
        }.getOrDefault(false)
        if (allow) placeCallUnmodified() else cancelCall()
    }
}
