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
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.RecordedRequest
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



    private fun syncServer(replayStatus: Int, currentUserId: Int = 42): MockWebServer {
        val server = MockWebServer()
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                val path = request.path?.substringBefore("?")
                return when {
                    path == "/api/v1/auth/me" ->
                        MockResponse().setHeader("Content-Type", "application/json").setBody("""{"id":$currentUserId}""")
                    path == "/api/v1/sales" && request.method == "POST" ->
                        MockResponse().setResponseCode(replayStatus)
                            .setHeader("Content-Type", "application/json")
                            .setBody("""{"error":"queued sale replay rejected"}""")
                    path == "/api/v1/sync" ->
                        MockResponse().setHeader("Content-Type", "application/json")
                            .setBody("""{"changes":[],"next_cursor":1,"has_more":false}""")
                    path == "/api/v1/dashboard" || path == "/api/v1/profile" || path == "/api/v1/settings" ->
                        MockResponse().setHeader("Content-Type", "application/json").setBody("{}")
                    else ->
                        MockResponse().setHeader("Content-Type", "application/json").setBody("[]")
                }
            }
        }
        server.start()
        return server
    }

    private fun assertReplayFailure(status: Int, expectedPending: Int, expectedConflicts: Int, expectedRetryable: Boolean) {
        val server = syncServer(status)
        try {
            NativeOfflineStore.enqueueSale(
                context,
                JSONObject().put("operation_id", "offline-sync-operation-$status").put("customer_name", "Queued customer"),
                ownerUserId = 42
            )
            val api = OmaApi(
                context,
                server.url("/api").toString().removeSuffix("/"),
                tokenProvider = { "offline-sync-token" },
                sessionClearer = {}
            )
            val result = runBlocking { NativeOfflineSync.run(context, api) }
            assertEquals(expectedPending, result.pendingSales)
            assertEquals(expectedConflicts, result.conflicts)
            assertEquals(expectedRetryable, result.retryable)
            assertEquals(expectedPending, NativeOfflineStore.pendingCount(context))
            assertEquals(expectedConflicts, NativeOfflineStore.conflictCount(context))
            val replayRequest = server.takeRequest()
            assertEquals("/api/v1/auth/me", replayRequest.path)
            val saleRequest = server.takeRequest()
            assertEquals("POST", saleRequest.method)
            assertEquals("/api/v1/sales", saleRequest.path)
        } finally {
            server.shutdown()
            NativeOfflineStore.saveQueue(context, JSONArray())
        }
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



    @Test
    fun forbiddenQueuedSaleRemainsPendingWithoutBecomingAValidationConflict() {
        assertReplayFailure(status = 403, expectedPending = 1, expectedConflicts = 0, expectedRetryable = false)
    }

    @Test
    fun businessValidationRejectionBecomesAConflictAndIsNotBlindlyRetried() {
        assertReplayFailure(status = 409, expectedPending = 0, expectedConflicts = 1, expectedRetryable = false)
    }

    @Test
    fun serverFailureKeepsQueuedSalePendingForAutomaticRetry() {
        assertReplayFailure(status = 503, expectedPending = 1, expectedConflicts = 0, expectedRetryable = true)
    }



    @Test
    fun partialChangeFeedFailureKeepsCommittedPageAndCursorForTheNextSync() {
        val server = MockWebServer()
        var feedRequests = 0
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                return when (request.path?.substringBefore("?")) {
                    "/api/v1/auth/me" ->
                        MockResponse().setHeader("Content-Type", "application/json").setBody("""{"id":42}""")
                    "/api/v1/sync" -> {
                        feedRequests++
                        if (feedRequests == 1) {
                            MockResponse().setHeader("Content-Type", "application/json")
                                .setBody("""{"changes":[{"sequence":7,"entity_type":"sale"}],"next_cursor":7,"has_more":true}""")
                        } else {
                            MockResponse().setResponseCode(503)
                                .setHeader("Content-Type", "application/json")
                                .setBody("""{"error":"change feed temporarily unavailable"}""")
                        }
                    }
                    else -> MockResponse().setHeader("Content-Type", "application/json").setBody("[]")
                }
            }
        }
        server.start()
        try {
            val api = OmaApi(
                context,
                server.url("/api").toString().removeSuffix("/"),
                tokenProvider = { "offline-sync-token" },
                sessionClearer = {}
            )
            val result = runBlocking { NativeOfflineSync.run(context, api) }

            assertTrue(result.retryable)
            assertEquals(1, result.changesReceived)
            assertEquals(7L, result.cursor)
            assertEquals(7L, NativeOfflineStore.cursor(context, 42))
            assertEquals(1, NativeOfflineStore.changes(context, 42).length())
            assertEquals(7, NativeOfflineStore.changes(context, 42).getJSONObject(0).getInt("sequence"))
            assertEquals(2, feedRequests)
        } finally {
            server.shutdown()
        }
    }



    @Test
    fun accountSwitchMarksAnotherStaffMembersQueuedSaleAndNeverPostsIt() {
        val server = syncServer(replayStatus = 201, currentUserId = 43)
        try {
            NativeOfflineStore.enqueueSale(
                context,
                JSONObject().put("operation_id", "offline-account-mismatch-001").put("customer_name", "Account 42 sale"),
                ownerUserId = 42
            )
            val api = OmaApi(
                context,
                server.url("/api").toString().removeSuffix("/"),
                tokenProvider = { "account-43-token" },
                sessionClearer = {}
            )

            val result = runBlocking { NativeOfflineSync.run(context, api) }

            assertEquals(0, result.pendingSales)
            assertEquals(1, result.conflicts)
            assertEquals(1, NativeOfflineStore.conflictCount(context))
            assertEquals("account_mismatch", NativeOfflineStore.queue(context).getJSONObject(0).getString("status"))
            assertEquals("/api/v1/auth/me", server.takeRequest().path)
            val next = server.takeRequest()
            assertEquals("GET", next.method)
            assertTrue(next.path!!.startsWith("/api/v1/sync"))
        } finally {
            server.shutdown()
            NativeOfflineStore.saveQueue(context, JSONArray())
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


    @Test
    fun transientSaleFailureRetriesAfterReconnectAndUsesSavedChangeCursor() {
        val server = MockWebServer()
        var saleAttempts = 0
        val syncPaths = mutableListOf<String>()
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                val path = request.path ?: ""
                return when {
                    path.substringBefore("?") == "/api/v1/auth/me" ->
                        MockResponse().setHeader("Content-Type", "application/json").setBody("""{"id":42}""")
                    path.substringBefore("?") == "/api/v1/sales" && request.method == "POST" -> {
                        saleAttempts++
                        if (saleAttempts == 1) {
                            MockResponse().setResponseCode(503)
                                .setHeader("Content-Type", "application/json")
                                .setBody("""{"error":"temporary outage"}""")
                        } else {
                            MockResponse().setResponseCode(201)
                                .setHeader("Content-Type", "application/json")
                                .setBody("""{"id":990,"order_id":"OMB-990"}""")
                        }
                    }
                    path.substringBefore("?") == "/api/v1/sync" -> {
                        syncPaths.add(path)
                        MockResponse().setHeader("Content-Type", "application/json")
                            .setBody("""{"changes":[],"next_cursor":1,"has_more":false}""")
                    }
                    path.substringBefore("?") == "/api/v1/dashboard" ||
                        path.substringBefore("?") == "/api/v1/profile" ||
                        path.substringBefore("?") == "/api/v1/settings" ->
                        MockResponse().setHeader("Content-Type", "application/json").setBody("{}")
                    else -> MockResponse().setHeader("Content-Type", "application/json").setBody("[]")
                }
            }
        }
        server.start()
        try {
            NativeOfflineStore.enqueueSale(
                context,
                JSONObject().put("operation_id", "offline-reconnect-operation-001").put("customer_name", "Reconnect customer"),
                ownerUserId = 42
            )
            fun api() = OmaApi(
                context,
                server.url("/api").toString().removeSuffix("/"),
                tokenProvider = { "offline-reconnect-token" },
                sessionClearer = {}
            )

            val first = runBlocking { NativeOfflineSync.run(context, api()) }
            assertTrue(first.retryable)
            assertEquals(1, first.pendingSales)
            assertEquals(0, first.syncedSales)

            val second = runBlocking { NativeOfflineSync.run(context, api()) }
            assertEquals(1, second.syncedSales)
            assertEquals(0, second.pendingSales)
            assertFalse(second.retryable)
            assertEquals(2, saleAttempts)
            assertEquals(2, syncPaths.size)
            assertTrue(syncPaths[0].contains("cursor=0"))
            assertTrue(syncPaths[1].contains("cursor=1"))
        } finally {
            server.shutdown()
            NativeOfflineStore.saveQueue(context, JSONArray())
        }
    }

}
