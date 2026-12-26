package org.familly.mdm

import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.provider.MediaStore

// Keep exact names for downloaded editions and for older installations where
// the gallery is hidden and Android no longer resolves its activities.
internal val photoPackages = setOf(
    "com.google.android.apps.photos", "com.google.android.apps.photosgo",
    "com.android.gallery3d", "com.android.gallery", "com.sec.android.gallery3d",
    "com.miui.gallery", "com.huawei.photos", "com.coloros.gallery3d",
    "com.oplus.gallery", "com.oneplus.gallery",
    "com.android.camera", "com.android.camera2", "com.google.android.GoogleCamera",
    "com.sec.android.app.camera",
)

// Shared by the local switches, the remote inventory and previously queued commands.
internal fun canManageApp(name: String, flags: Int, manager: String, supervision: Boolean = false): Boolean =
    name != manager && name !in photoPackages && !supervision &&
        flags and (ApplicationInfo.FLAG_SYSTEM or ApplicationInfo.FLAG_UPDATED_SYSTEM_APP) == 0

// A downloaded editor, browser or messenger that can open images is not a system gallery.
@Suppress("DEPRECATION")
internal fun systemPhotoPackages(pm: PackageManager): Set<String> = buildSet {
    val flags = PackageManager.MATCH_SYSTEM_ONLY or PackageManager.MATCH_UNINSTALLED_PACKAGES
    for (intent in listOf(
        Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_APP_GALLERY),
        Intent(MediaStore.INTENT_ACTION_STILL_IMAGE_CAMERA),
    )) {
        pm.queryIntentActivities(intent, flags).forEach { add(it.activityInfo.packageName) }
    }
}
