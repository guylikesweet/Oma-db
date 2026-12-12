package com.omagroup.salesapp.preview

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class NativePermissionPolicyTest {
    @Test
    fun notificationsAreNotRuntimeRequestedBeforeAndroid13() {
        assertFalse(NativePermissionPolicy.shouldRequestNotifications(32, alreadyGranted = false))
        assertFalse(NativePermissionPolicy.shouldRequestNotifications(32, alreadyGranted = true))
    }

    @Test
    fun notificationsAreRequestedOnlyWhenAndroid13OrLaterPermissionIsMissing() {
        assertTrue(NativePermissionPolicy.shouldRequestNotifications(33, alreadyGranted = false))
        assertTrue(NativePermissionPolicy.shouldRequestNotifications(36, alreadyGranted = false))
        assertFalse(NativePermissionPolicy.shouldRequestNotifications(33, alreadyGranted = true))
    }

    @Test
    fun microphonePermissionIsRequestedOnlyWhenVoiceRecordingNeedsIt() {
        assertTrue(NativePermissionPolicy.shouldRequestMicrophone(alreadyGranted = false))
        assertFalse(NativePermissionPolicy.shouldRequestMicrophone(alreadyGranted = true))
    }
}
