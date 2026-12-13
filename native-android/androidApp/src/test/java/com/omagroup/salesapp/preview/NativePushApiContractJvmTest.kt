package com.omagroup.salesapp.preview

import android.content.Context
import androidx.test.core.app.ApplicationProvider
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
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class NativePushApiContractJvmTest {
    private val context: Context = ApplicationProvider.getApplicationContext()
    private val server = MockWebServer()
    private lateinit var api: OmaApi

    @Before
    fun setUp() {
        server.start()
        api = OmaApi(context, server.url("/api").toString().removeSuffix("/"), tokenProvider = { "push-contract-token" })
    }

    @After
    fun tearDown() {
        server.shutdown()
    }

    @Test
    fun deviceRegistrationUsesAuthenticatedAndroidPlatformAndChannelVersion() {
        server.enqueue(
            MockResponse().setHeader("Content-Type", "application/json")
                .setBody("""{"registered":true}""")
        )
        val result = api.registerPushDevice("fcm-registration-token", "android", "native-1", "old-fcm-registration-token")
        val request = server.takeRequest()
        val body = JSONObject(request.body.readUtf8())

        assertEquals("POST", request.method)
        assertEquals("/api/v1/notifications/register-device", request.path)
        assertEquals("Bearer push-contract-token", request.getHeader("Authorization"))
        assertEquals("fcm-registration-token", body.getString("token"))
        assertEquals("android", body.getString("platform"))
        assertEquals("native-1", body.getString("notification_channel_version"))
        assertEquals("old-fcm-registration-token", body.getString("previous_token"))
        assertTrue(result.getBoolean("registered"))
    }

    @Test
    fun nativeNotificationChannelsMatchNormalExpressSeaAndChatPayloads() {
        assertEquals("oma_arrival_air_v3", nativeNotificationChannelId("batch_arrival", "air"))
        assertEquals("oma_arrival_air_v3", nativeNotificationChannelId("batch_arrival", "air_express"))
        assertEquals("oma_arrival_sea_v3", nativeNotificationChannelId("batch_arrival", "sea"))
        assertEquals("oma_chat_v3", nativeNotificationChannelId("chat_message", "sea"))
        assertEquals("oma_scanner_v3", nativeNotificationChannelId("stock_update", ""))
    }

    @Test
    fun duplicateNotificationIdsAreSuppressedAcrossDeliveryAttempts() {
        context.getSharedPreferences("oma_notification_delivery", Context.MODE_PRIVATE)
            .edit().clear().commit()

        assertTrue(NativeNotificationDeduper.shouldDisplay(context, "outbox-501"))
        assertFalse(NativeNotificationDeduper.shouldDisplay(context, "outbox-501"))
        assertTrue(NativeNotificationDeduper.shouldDisplay(context, "outbox-502"))
        assertTrue(NativeNotificationDeduper.shouldDisplay(context, null))
    }

    @Test
    fun unregisterUsesTheCurrentAccountTokenAndSurfacesAuthenticationFailure() {
        server.enqueue(
            MockResponse().setResponseCode(401)
                .setHeader("Content-Type", "application/json")
                .setBody("""{"error":"Authentication required"}""")
        )
        val failure = try {
            api.unregisterPushDevice("fcm-registration-token")
            throw AssertionError("Expected authentication failure")
        } catch (error: ApiException) {
            error
        }
        assertEquals(401, failure.statusCode)
        assertTrue(failure.message!!.contains("Authentication"))
        val request = server.takeRequest()
        assertEquals("POST", request.method)
        assertEquals("/api/v1/notifications/unregister-device", request.path)
        assertEquals("Bearer push-contract-token", request.getHeader("Authorization"))
        assertEquals("fcm-registration-token", JSONObject(request.body.readUtf8()).getString("token"))
    }
}
