package com.omagroup.salesapp.preview

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import kotlinx.coroutines.runBlocking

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


    @Test
    fun failedAccountVerificationNeverUploadsQueuedSalesAndKeepsThemRetryable() {
        val server = MockWebServer()
        server.start()
        try {
            server.enqueue(
                MockResponse().setResponseCode(401)
                    .setHeader("Content-Type", "application/json")
                    .setBody("""{"error":"Authentication required"}""")
            )
            NativeOfflineStore.enqueueSale(
                context,
                JSONObject().put("operation_id", "offline-account-verify-001").put("customer_name", "Queued customer"),
                ownerUserId = 42
            )
            val api = OmaApi(
                context,
                server.url("/api").toString().removeSuffix("/"),
                tokenProvider = { "offline-sync-token" },
                sessionClearer = {}
            )

            val result = runBlocking { NativeOfflineSync.run(context, api) }

            assertTrue(result.retryable)
            assertEquals(1, result.pendingSales)
            assertEquals(1, NativeOfflineStore.pendingCount(context))
            val request = server.takeRequest()
            assertEquals("GET", request.method)
            assertEquals("/api/v1/auth/me", request.path)
            assertEquals(0, server.requestCount - 1)
        } finally {
            server.shutdown()
        }
    }

}


    @Test
    fun cursorsAndChangeFeedsAreIsolatedByStaffAccount() {
        NativeOfflineStore.saveCursor(context, 12L, ownerUserId = 42)
        NativeOfflineStore.saveCursor(context, 29L, ownerUserId = 43)
        NativeOfflineStore.appendChanges(context, JSONArray().put(JSONObject().put("id", 420)), ownerUserId = 42)
        NativeOfflineStore.appendChanges(context, JSONArray().put(JSONObject().put("id", 430)), ownerUserId = 43)

        assertEquals(12L, NativeOfflineStore.cursor(context, 42))
        assertEquals(29L, NativeOfflineStore.cursor(context, 43))
        assertEquals(420, NativeOfflineStore.changes(context, 42).getJSONObject(0).getInt("id"))
        assertEquals(430, NativeOfflineStore.changes(context, 43).getJSONObject(0).getInt("id"))
        assertEquals(0, NativeOfflineStore.cursor(context, 44))
        assertEquals(0, NativeOfflineStore.changes(context, 44).length())
    }

    @Test
    fun changeFeedRetainsOnlyTheNewestTwoThousandEntries() {
        val changes = JSONArray()
        for (index in 0 until 2005) changes.put(JSONObject().put("id", index))
        NativeOfflineStore.appendChanges(context, changes, ownerUserId = 42)

        val stored = NativeOfflineStore.changes(context, 42)
        assertEquals(2000, stored.length())
        assertEquals(5, stored.getJSONObject(0).getInt("id"))
        assertEquals(2004, stored.getJSONObject(1999).getInt("id"))
    }

    @Test
    fun offlineQueueRejectsMissingAccountOrInvalidOperationIdentity() {
        try {
            NativeOfflineStore.enqueueSale(context, JSONObject().put("operation_id", "valid-operation"), ownerUserId = 0)
            throw AssertionError("Expected an invalid account owner to be rejected")
        } catch (expected: IllegalArgumentException) {
            assertEquals("Offline sale must be bound to the signed-in staff account.", expected.message)
        }
        try {
            NativeOfflineStore.enqueueSale(context, JSONObject().put("operation_id", "short"), ownerUserId = 42)
            throw AssertionError("Expected an invalid operation id to be rejected")
        } catch (expected: IllegalArgumentException) {
            assertEquals("Offline sale needs a stable server idempotency key.", expected.message)
        }
        assertEquals(0, NativeOfflineStore.queue(context).length())
    }
