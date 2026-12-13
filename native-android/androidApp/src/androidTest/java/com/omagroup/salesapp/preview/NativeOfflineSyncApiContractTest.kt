package com.omagroup.salesapp.preview

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class NativeOfflineSyncApiContractTest {
    private val context: Context = ApplicationProvider.getApplicationContext()
    private val server = MockWebServer()
    private lateinit var api: OmaApi

    @Before
    fun setUp() {
        server.start()
        TokenVault.clear(context)
        TokenVault.save(context, "offline-contract-token")
        api = OmaApi(context, server.url("/api").toString().removeSuffix("/"))
    }

    @After
    fun tearDown() {
        TokenVault.clear(context)
        server.shutdown()
    }

    @Test
    fun changeFeedUsesPersistedCursorAndBoundedPageSize() {
        server.enqueue(MockResponse().setHeader("Content-Type", "application/json")
            .setBody("""{"cursor":42,"next_cursor":44,"has_more":false,"changes":[{"id":44,"entity":"sale"}]}"""))
        val page = api.syncChanges(42, 500)
        val request = server.takeRequest()
        assertEquals("GET", request.method)
        assertEquals("/api/v1/sync?cursor=42&limit=500", request.path)
        assertEquals(44L, page.getLong("next_cursor"))
    }

    @Test
    fun queuedSaleReplayPreservesStableOperationIdAndOfflineOrigin() {
        server.enqueue(MockResponse().setResponseCode(201).setHeader("Content-Type", "application/json")
            .setBody("""{"id":88,"order_id":"OMA-88"}"""))
        val payload = JSONObject()
            .put("operation_id", "offline-sale-operation-88")
            .put("customer_name", "Offline customer")
            .put("items", org.json.JSONArray())
        api.replayQueuedSale(payload)
        val request = server.takeRequest()
        val body = JSONObject(request.body.readUtf8())
        assertEquals("POST", request.method)
        assertEquals("/api/v1/sales", request.path)
        assertEquals("offline-sale-operation-88", body.getString("operation_id"))
        assertTrue(body.getBoolean("offline_origin"))
    }

    @Test
    fun offlineSaleQueueIsEncryptedAndSurvivesStoreReload() {
        val payload = JSONObject()
            .put("operation_id", "offline-sale-operation-99")
            .put("customer_name", "Private offline customer")
            .put("customer_phone", "08012345678")
        NativeOfflineStore.enqueueSale(context, payload, ownerUserId = 42)
        val reloaded = NativeOfflineStore.queue(context)
        assertEquals(1, reloaded.length())
        assertEquals("offline-sale-operation-99", reloaded.getJSONObject(0).getString("operation_id"))
        assertEquals(42, reloaded.getJSONObject(0).getInt("owner_user_id"))
        val storedCiphertext = context.getSharedPreferences("oma_secure_session", Context.MODE_PRIVATE)
            .getString("secure_native_offline_sale_queue_v1", "").orEmpty()
        assertFalse(storedCiphertext.contains("Private offline customer"))
        assertTrue(storedCiphertext.isNotBlank())
    }

    @Test
    fun offlineSnapshotIsVisibleOnlyToTheStaffAccountThatCreatedIt() {
        NativeOfflineStore.saveSnapshot(
            context,
            JSONObject().put("owner_user_id", 42).put("sales", org.json.JSONArray().put(JSONObject().put("id", 1)))
        )
        assertEquals(1, NativeOfflineStore.snapshot(context, 42).getJSONArray("sales").length())
        assertEquals(0, NativeOfflineStore.snapshot(context, 43).length())
    }

    @Test
    fun offlineSnapshotsRemainIndependentAcrossStaffAccountSwitches() {
        NativeOfflineStore.saveSnapshot(context, JSONObject().put("owner_user_id", 42).put("sales", org.json.JSONArray().put(JSONObject().put("id", 420))))
        NativeOfflineStore.saveSnapshot(context, JSONObject().put("owner_user_id", 43).put("sales", org.json.JSONArray().put(JSONObject().put("id", 430))))

        assertEquals(420, NativeOfflineStore.snapshot(context, 42).getJSONArray("sales").getJSONObject(0).getInt("id"))
        assertEquals(430, NativeOfflineStore.snapshot(context, 43).getJSONArray("sales").getJSONObject(0).getInt("id"))
    }

    @Test
    fun identicalOperationIdsDoNotSuppressDifferentStaffAccountsOfflineSales() {
        val first = JSONObject().put("operation_id", "shared-operation-id-01").put("customer_name", "Staff A")
        val second = JSONObject().put("operation_id", "shared-operation-id-01").put("customer_name", "Staff B")
        NativeOfflineStore.enqueueSale(context, first, ownerUserId = 42)
        NativeOfflineStore.enqueueSale(context, second, ownerUserId = 43)

        val queue = NativeOfflineStore.queue(context)
        assertEquals(2, queue.length())
        assertEquals(42, queue.getJSONObject(0).getInt("owner_user_id"))
        assertEquals(43, queue.getJSONObject(1).getInt("owner_user_id"))
    }

    @Test
    fun offlineSyncCursorAndChangeFeedAreScopedPerStaffAccount() {
        NativeOfflineStore.saveCursor(context, 12L, ownerUserId = 42)
        NativeOfflineStore.saveCursor(context, 29L, ownerUserId = 43)
        NativeOfflineStore.appendChanges(context, org.json.JSONArray().put(JSONObject().put("id", 12)), ownerUserId = 42)
        NativeOfflineStore.appendChanges(context, org.json.JSONArray().put(JSONObject().put("id", 29)), ownerUserId = 43)
        assertEquals(12L, NativeOfflineStore.cursor(context, 42))
        assertEquals(29L, NativeOfflineStore.cursor(context, 43))
        assertEquals(12, NativeOfflineStore.changes(context, 42).getJSONObject(0).getInt("id"))
        assertEquals(29, NativeOfflineStore.changes(context, 43).getJSONObject(0).getInt("id"))
    }

    @Test
    fun pushRegistrationUsesAuthenticatedPlatformContract() {
        server.enqueue(MockResponse().setHeader("Content-Type", "application/json").setBody("""{"registered":true}"""))
        api.registerPushDevice("fcm-token-123", "android", "native-1")
        val request = server.takeRequest()
        val body = JSONObject(request.body.readUtf8())
        assertEquals("POST", request.method)
        assertEquals("/api/v1/notifications/register-device", request.path)
        assertEquals("android", body.getString("platform"))
        assertEquals("native-1", body.getString("notification_channel_version"))
        assertEquals("fcm-token-123", body.getString("token"))
    }

    @Test
    fun pushUnregistrationUsesAuthenticatedDeviceTokenContract() {
        server.enqueue(MockResponse().setHeader("Content-Type", "application/json")
            .setBody("""{"registered":false}"""))
        api.unregisterPushDevice("fcm-token-to-remove")
        val request = server.takeRequest()
        val body = JSONObject(request.body.readUtf8())
        assertEquals("POST", request.method)
        assertEquals("/api/v1/notifications/unregister-device", request.path)
        assertEquals("Bearer offline-contract-token", request.getHeader("Authorization"))
        assertEquals("fcm-token-to-remove", body.getString("token"))
    }

    @Test
    fun pushDiagnosticsExposeDeviceHealthWithoutReturningRegistrationTokens() {
        server.enqueue(MockResponse().setHeader("Content-Type", "application/json")
            .setBody("""{"firebase_configured":true,"devices":[{"id":7,"platform":"android","enabled":true,"channel_version":"native-1"}],"pending_outbox":2,"failed_outbox":0,"recent_errors":[]}"""))
        val result = api.notificationDiagnostic()
        val request = server.takeRequest()
        assertEquals("GET", request.method)
        assertEquals("/api/v1/notifications/diagnostic", request.path)
        assertEquals("Bearer offline-contract-token", request.getHeader("Authorization"))
        assertTrue(result.getBoolean("firebase_configured"))
        assertEquals(2, result.getInt("pending_outbox"))
        assertFalse(result.getJSONArray("devices").getJSONObject(0).has("token"))
    }
}
