package com.omagroup.salesapp.preview

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class NativeOfflineIdentityTest {
    @Test
    fun snapshotsAndSyncCursorsUseDistinctKeysForEachStaffAccount() {
        assertEquals("native_offline_sync_snapshot_v1_42", NativeOfflineIdentity.scopedKey("native_offline_sync_snapshot_v1", 42))
        assertEquals("native_offline_sync_snapshot_v1_43", NativeOfflineIdentity.scopedKey("native_offline_sync_snapshot_v1", 43))
        assertFalse(
            NativeOfflineIdentity.scopedKey("native_offline_sync_snapshot_v1", 42) ==
                NativeOfflineIdentity.scopedKey("native_offline_sync_snapshot_v1", 43)
        )
    }

    @Test
    fun operationIdsAreDeduplicatedWithinAnAccountButNotAcrossAccounts() {
        assertTrue(NativeOfflineIdentity.isDuplicateOperation(42, 42, "operation-123", "operation-123"))
        assertFalse(NativeOfflineIdentity.isDuplicateOperation(42, 43, "operation-123", "operation-123"))
        assertFalse(NativeOfflineIdentity.isDuplicateOperation(42, 42, "operation-123", "operation-456"))
    }

    @Test(expected = IllegalArgumentException::class)
    fun offlineIdentityRejectsUnscopedAccountIds() {
        NativeOfflineIdentity.scopedKey("snapshot", 0)
    }
}
