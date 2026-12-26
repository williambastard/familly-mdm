package org.familly.mdm

import android.app.Activity
import android.app.admin.DeviceAdminReceiver
import android.app.admin.DevicePolicyManager
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.util.Log

internal const val FAMILY_SETUP_PENDING = "familySetupPending"

private fun Context.isFamilyDeviceOwner(): Boolean =
    getSystemService(DevicePolicyManager::class.java)?.isDeviceOwnerApp(packageName) == true

// Some Android versions deliver both the broadcast and the compliance activity.
// The policy must be safe to apply twice, never to an ordinary device admin.
private fun Context.applyInitialPolicy(): Boolean {
    if (!isFamilyDeviceOwner()) return false
    return try {
        FamilyPolicy.onProvisioned(this)
        true
    } catch (error: Exception) {
        Log.e("FamillyMDM", "Impossible d’appliquer la politique initiale.", error)
        false
    }
}

class FamilyAdminReceiver : DeviceAdminReceiver() {
    override fun onEnabled(context: Context, intent: Intent) {
        // Android can replace the active admin record when a parent accepts additional policies.
        if (AdminAuth(context).configured) context.applyInitialPolicy()
    }

    override fun onProfileProvisioningComplete(context: Context, intent: Intent) {
        context.applyInitialPolicy()
    }
}

class GetProvisioningModeActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val mode = DevicePolicyManager.PROVISIONING_MODE_FULLY_MANAGED_DEVICE
        val allowed = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            intent.getIntegerArrayListExtra(DevicePolicyManager.EXTRA_PROVISIONING_ALLOWED_PROVISIONING_MODES)
        } else null
        if (intent.action == DevicePolicyManager.ACTION_GET_PROVISIONING_MODE &&
            (allowed == null || mode in allowed)
        ) {
            setResult(RESULT_OK, Intent().putExtra(DevicePolicyManager.EXTRA_PROVISIONING_MODE, mode))
        }
        finish()
    }
}

class PolicyComplianceActivity : Activity() {
    private val pending get() =
        getSharedPreferences("device", MODE_PRIVATE).getBoolean(FAMILY_SETUP_PENDING, false)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (intent.action != DevicePolicyManager.ACTION_ADMIN_POLICY_COMPLIANCE ||
            !isFamilyDeviceOwner()
        ) {
            finish()
        } else if (AdminAuth(this).configured && !pending) {
            complete()
        } else if (savedInstanceState == null) {
            startActivityForResult(Intent(this, MainActivity::class.java), CREATE_ADMIN)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        // Check the persisted account, never credentials or success flags in an intent.
        if (requestCode == CREATE_ADMIN) complete()
    }

    private fun complete() {
        if (AdminAuth(this).configured && isFamilyDeviceOwner()) {
            // Back or a process restart must not turn a failed submission into a completed setup.
            if (pending) {
                startActivityForResult(Intent(this, MainActivity::class.java), CREATE_ADMIN)
                return
            }
            if (applyInitialPolicy()) setResult(RESULT_OK)
        }
        finish()
    }

    private companion object {
        const val CREATE_ADMIN = 1
    }
}
