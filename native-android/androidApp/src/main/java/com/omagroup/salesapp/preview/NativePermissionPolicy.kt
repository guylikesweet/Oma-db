package com.omagroup.salesapp.preview

/** Runtime permission decisions shared by the UI and JVM regression tests. */
internal object NativePermissionPolicy {
    fun shouldRequestNotifications(sdkInt: Int, alreadyGranted: Boolean): Boolean =
        sdkInt >= 33 && !alreadyGranted

    fun shouldRequestMicrophone(alreadyGranted: Boolean): Boolean = !alreadyGranted
}
