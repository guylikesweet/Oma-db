package com.omagroup.salesapp.preview

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class NativeOfflineStoreJvmTest {
    private val context: Context = ApplicationProvider.getApplicationContext()
    private val values = linkedMapOf<String, String>()
    private val adapter = object : SecureValueTestAdapter {
        override fun put(key: String, value: String) { values[key] = value }
        override fun get(key: String): String? = values[key]
        override fun remove(key: String) { values.remove(key) }
        override fun clear() { values.clear() }
    }

    @Before
    fun setUp() {
        TokenVault.secureValueTestAdapter = adapter
        TokenVault.clear(context)
    }

    @After
    fun tearDown() {
        TokenVault.secureValueTestAdapter = null
    }

    @Test
    fun snapshotsRemainIndependentAcrossStaffAccountSwitches() {
        NativeOfflineStore.saveSnapshot(context, JSONObject().put("owner_user_id", 42).put("sales", JSONArray().put(JSONObject().put("id", 420))))
        NativeOfflineStore.saveSnapshot(context, JSONObject().put("owner_user_id", 43).put("sales", JSONArray().put(JSONObject().put("id", 430))))

        assertEquals(420, NativeOfflineStore.snapshot(context, 42).getJSONArray("sales").getJSONObject(0).getInt("id"))
        assertEquals(430, NativeOfflineStore.snapshot(context, 43).getJSONArray("sales").getJSONObject(0).getInt("id"))
        assertEquals(0, NativeOfflineStore.snapshot(context, 44).optJSONArray("sales")?.length() ?: 0)
    }

    @Test
    fun duplicateOperationIdsAreAccountScopedAndSameAccountReplaysAreSuppressed() {
        NativeOfflineStore.enqueueSale(context, JSONObject().put("operation_id", "shared-operation").put("customer_name", "Account A"), ownerUserId = 42)
        NativeOfflineStore.enqueueSale(context, JSONObject().put("operation_id", "shared-operation").put("customer_name", "Account A duplicate"), ownerUserId = 42)
        NativeOfflineStore.enqueueSale(context, JSONObject().put("operation_id", "shared-operation").put("customer_name", "Account B"), ownerUserId = 43)

        val queue = NativeOfflineStore.queue(context)
        assertEquals(2, queue.length())
        assertEquals(42, queue.getJSONObject(0).getInt("owner_user_id"))
        assertEquals(43, queue.getJSONObject(1).getInt("owner_user_id"))
        assertFalse(queue.getJSONObject(0).optString("customer_name").contains("duplicate"))
    }
}
