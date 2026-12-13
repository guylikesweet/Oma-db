package com.omagroup.salesapp.preview

import androidx.test.core.app.ApplicationProvider
import android.content.Context
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.json.JSONObject

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class NativeApiContractJvmTest {
    private lateinit var context: Context
    private lateinit var server: MockWebServer
    private lateinit var api: OmaApi
    private var sessionToken: String? = null
    private var savedBiometric: String? = null
    private var savedUsername: String? = null

    @Before
    fun setUp() {
        context = ApplicationProvider.getApplicationContext()
        server = MockWebServer()
        server.start()
        sessionToken = null
        api = OmaApi(context, server.url("/api").toString().removeSuffix("/"), tokenProvider = { sessionToken }, sessionWriter = { token, biometric, username -> sessionToken = token; savedBiometric = biometric; savedUsername = username }, sessionClearer = { sessionToken = null })
    }

    @After
    fun tearDown() {
        server.shutdown()
    }

    @Test
    fun productionPreviewBlocksBusinessWritesByDefault() = runBlocking {
        sessionToken = "read-only-preview-token"
        val productionApi = OmaApi(context, OmaApi.PRODUCTION_API_BASE_URL)
        assertFalse(productionApi.writesAllowed())

        val error = runCatching {
            withContext(Dispatchers.IO) {
                productionApi.createSale("Customer", "", "", "", "Lagos", "", org.json.JSONArray(), "Pending", "preorder", "blocked-op")
            }
        }.exceptionOrNull()

        assertTrue(error is ApiException)
        assertEquals(403, (error as ApiException).statusCode)
        assertTrue(error.message!!.contains("read-only mode"))
        assertEquals(0, server.requestCount)
    }

    @Test
    fun passwordLoginUsesUnauthenticatedEndpointAndPassesSessionToSecureStore() = runBlocking {
        server.enqueue(MockResponse().setResponseCode(200).setBody(
            """{"token":"issued-access-token","biometric_credential":"device-secret","user":{"id":7,"username":"staff.one","role":"staff","is_admin":false}}"""
        ))

        val response = withContext(Dispatchers.IO) { api.login("staff.one", "password123") }
        val request = server.takeRequest()

        assertEquals("POST", request.method)
        assertEquals("/api/v1/auth/login", request.path)
        assertNull(request.getHeader("Authorization"))
        assertEquals("staff.one", JSONObject(request.body.readUtf8()).getString("username"))
        assertEquals(7, response.getJSONObject("user").getInt("id"))
        assertTrue(api.hasSession())
        assertEquals("issued-access-token", sessionToken)
        assertEquals("device-secret", savedBiometric)
        assertEquals("staff.one", savedUsername)
    }

    @Test
    fun authenticatedDashboardSendsBearerTokenAndParsesLivePayload() = runBlocking {
        sessionToken = "contract-test-token"
        server.enqueue(MockResponse().setResponseCode(200).setBody("""{"sales_today":12500,"low_stock_count":3}"""))

        val result = withContext(Dispatchers.IO) { api.dashboard() }
        val request = server.takeRequest()

        assertEquals("GET", request.method)
        assertEquals("/api/v1/dashboard", request.path)
        assertEquals("Bearer contract-test-token", request.getHeader("Authorization"))
        assertEquals(12500.0, result.getDouble("sales_today"), 0.0)
        assertEquals(3, result.getInt("low_stock_count"))
    }

    @Test
    fun expiredSessionIsRejectedAndLocalAccessTokenIsCleared() = runBlocking {
        sessionToken = "expired-token"
        server.enqueue(MockResponse().setResponseCode(401).setBody("""{"error":"Session expired"}"""))

        val error = runCatching { withContext(Dispatchers.IO) { api.me() } }.exceptionOrNull()

        assertTrue(error is ApiException)
        assertEquals(401, (error as ApiException).statusCode)
        assertFalse(api.hasSession())
    }

    @Test
    fun patchRequestsCarryJsonBodiesAndOperationIds() = runBlocking {
        sessionToken = "admin-token"
        server.enqueue(MockResponse().setResponseCode(200).setBody("""{"ok":true}"""))

        withContext(Dispatchers.IO) { api.updateUser(42, JSONObject().put("role", "staff")) }
        val request = server.takeRequest()

        assertEquals("PATCH", request.method)
        assertEquals("/api/v1/users/42", request.path)
        assertEquals("Bearer admin-token", request.getHeader("Authorization"))
        val body = request.body.readUtf8()
        assertTrue(body.contains("\"operation_id\""))
        assertTrue(body.contains("\"role\":\"staff\""))
    }

    @Test
    fun saleCreationUsesStableCallerSuppliedIdempotencyKey() = runBlocking {
        sessionToken = "staff-token"
        server.enqueue(MockResponse().setResponseCode(201).setBody("""{"id":9,"order_id":"OMA-TEST"}"""))
        val items = org.json.JSONArray().put(JSONObject().put("product_id", 4).put("qty", 2).put("unit_price", 2500).put("shared_space_eligible", true))

        withContext(Dispatchers.IO) {
            api.createSale("Test Customer", "08000000000", "Address", "Lagos", "Lagos", "", items, "Pending", "preorder", "stable-operation-123")
        }
        val request = server.takeRequest()
        assertEquals("POST", request.method)
        assertEquals("/api/v1/sales", request.path)
        val body = JSONObject(request.body.readUtf8())
        assertEquals("stable-operation-123", body.getString("operation_id"))
        assertEquals("preorder", body.getString("sale_type"))
        assertEquals("Pending", body.getString("payment_status"))
        assertEquals(4, body.getJSONArray("items").getJSONObject(0).getInt("product_id"))
        assertTrue(body.getJSONArray("items").getJSONObject(0).getBoolean("shared_space_eligible"))
    }

    @Test
    fun serverErrorsRemainVisibleAndDoNotEraseValidSession() = runBlocking {
        sessionToken = "still-valid-token"
        server.enqueue(MockResponse().setResponseCode(500).setBody("""{"error":"Temporary server failure"}"""))

        val error = runCatching { withContext(Dispatchers.IO) { api.dashboard() } }.exceptionOrNull()

        assertTrue(error is ApiException)
        assertEquals(500, (error as ApiException).statusCode)
        assertTrue(error.message!!.contains("Temporary server failure"))
        assertTrue(api.hasSession())
    }

    @Test
    fun nonJsonServerErrorsStillProduceUsefulApiException() = runBlocking {
        sessionToken = "still-valid-token"
        server.enqueue(MockResponse().setResponseCode(502).setBody("Bad gateway"))

        val error = runCatching { withContext(Dispatchers.IO) { api.dashboard() } }.exceptionOrNull()

        assertTrue(error is ApiException)
        assertEquals(502, (error as ApiException).statusCode)
        assertTrue(error.message!!.contains("Bad gateway"))
    }

    @Test
    fun validationErrorsPreserveServerMessage() = runBlocking {
        sessionToken = "staff-token"
        server.enqueue(MockResponse().setResponseCode(400).setBody("""{"error":"Customer state is required."}"""))

        val error = runCatching {
            withContext(Dispatchers.IO) { api.createUser("", "password123", "staff") }
        }.exceptionOrNull()

        assertTrue(error is ApiException)
        assertEquals(400, (error as ApiException).statusCode)
        assertEquals("Customer state is required.", error.message)
    }

    @Test
    fun forbiddenAndRateLimitedResponsesRemainExplicit() = runBlocking {
        sessionToken = "staff-token"
        server.enqueue(MockResponse().setResponseCode(403).setBody("""{"error":"Administrator access required"}"""))
        val forbidden = runCatching { withContext(Dispatchers.IO) { api.settings() } }.exceptionOrNull()
        assertTrue(forbidden is ApiException)
        assertEquals(403, (forbidden as ApiException).statusCode)

        server.enqueue(MockResponse().setResponseCode(429).setBody("""{"error":"Too many requests"}"""))
        val limited = runCatching { withContext(Dispatchers.IO) { api.dashboard() } }.exceptionOrNull()
        assertTrue(limited is ApiException)
        assertEquals(429, (limited as ApiException).statusCode)
    }
    @Test
    fun allSalesLoadsEveryPageUntilTheServerReturnsAShortPage() = runBlocking {
        sessionToken = "staff-token"
        server.enqueue(MockResponse().setResponseCode(200).setBody("""[{"id":3},{"id":2}]"""))
        server.enqueue(MockResponse().setResponseCode(200).setBody("""[{"id":1}]"""))

        val result = withContext(Dispatchers.IO) { api.allSales(pageSize = 2) }

        assertEquals(3, result.length())
        assertEquals(3, result.getJSONObject(0).getInt("id"))
        assertEquals(1, result.getJSONObject(2).getInt("id"))
        assertEquals("/api/v1/sales?limit=2&offset=0", server.takeRequest().path)
        assertEquals("/api/v1/sales?limit=2&offset=2", server.takeRequest().path)
    }

    @Test
    fun salesSearchIsEncodedAndSentToTheServer() = runBlocking {
        sessionToken = "staff-token"
        server.enqueue(MockResponse().setResponseCode(200).setBody("[]"))

        withContext(Dispatchers.IO) { api.sales(query = "Ada Smith") }

        assertEquals("/api/v1/sales?limit=100&offset=0&q=Ada+Smith", server.takeRequest().path)
    }


    @Test
    fun privateAnnieChatAndApprovedTeamMemoUseTheServerEnforcedEndpoints() = runBlocking {
        sessionToken = "primary-admin-token"
        server.enqueue(MockResponse().setResponseCode(200).setBody("[]"))
        server.enqueue(MockResponse().setResponseCode(201).setBody("""{"admin_message":{"sender":"admin"},"assistant_message":{"sender":"annie"}}"""))
        server.enqueue(MockResponse().setResponseCode(201).setBody("""{"sent":true,"private_message":{"sender":"annie"}}"""))

        withContext(Dispatchers.IO) {
            api.anniePrivateMessages()
            api.sendAnniePrivateMessage("Summarise today's sales.")
            api.sendAnnieMemoToTeam("TEAM MEMO\n\nPlease review the new shipping process.")
        }

        val read = server.takeRequest()
        assertEquals("GET", read.method)
        assertEquals("/api/v1/annie/private-chat", read.path)
        assertEquals("Bearer primary-admin-token", read.getHeader("Authorization"))
        val privateSend = server.takeRequest()
        assertEquals("POST", privateSend.method)
        assertEquals("/api/v1/annie/private-chat", privateSend.path)
        assertEquals("Summarise today's sales.", JSONObject(privateSend.body.readUtf8()).getString("content"))
        val teamMemo = server.takeRequest()
        assertEquals("POST", teamMemo.method)
        assertEquals("/api/v1/annie/private-chat/send-to-team", teamMemo.path)
        assertTrue(JSONObject(teamMemo.body.readUtf8()).getString("content").contains("TEAM MEMO"))
    }

    @Test
    fun privateAnnieAccessDenialRemainsServerAuthoritative() = runBlocking {
        sessionToken = "ordinary-staff-token"
        server.enqueue(MockResponse().setResponseCode(403).setBody("""{"error":"Primary administrator access required."}"""))
        val failure = runCatching { withContext(Dispatchers.IO) { api.anniePrivateMessages() } }.exceptionOrNull()
        assertTrue(failure is ApiException)
        assertEquals(403, (failure as ApiException).statusCode)
        assertEquals("Primary administrator access required.", failure.message)
    }


    @Test
    fun courierRateManagementUsesTheAuditedServerEndpointsAndOperationIds() = runBlocking {
        sessionToken = "courier-admin-token"
        server.enqueue(MockResponse().setResponseCode(200).setBody("[]"))
        server.enqueue(MockResponse().setResponseCode(201).setBody("""{"id":4,"state":"Lagos","rate_per_cbm":5000}"""))
        server.enqueue(MockResponse().setResponseCode(200).setBody("""{"id":4,"state":"Ogun","rate_per_cbm":5500}"""))
        server.enqueue(MockResponse().setResponseCode(200).setBody("""{"ok":true,"id":4}"""))
        withContext(Dispatchers.IO) {
            api.courierRates()
            api.createCourierRate("Lagos", "5000", "courier-create-001")
            api.updateCourierRate(4, "Ogun", "5500", "courier-update-001")
            api.deleteCourierRate(4, "courier-delete-001")
        }
        assertEquals("/api/v1/courier-rates", server.takeRequest().path)
        val create = server.takeRequest()
        assertEquals("POST", create.method)
        assertEquals("/api/v1/courier-rates", create.path)
        assertEquals("courier-create-001", JSONObject(create.body.readUtf8()).getString("operation_id"))
        val update = server.takeRequest()
        assertEquals("PUT", update.method)
        assertEquals("/api/v1/courier-rates/4", update.path)
        assertEquals("courier-update-001", JSONObject(update.body.readUtf8()).getString("operation_id"))
        val delete = server.takeRequest()
        assertEquals("DELETE", delete.method)
        assertEquals("/api/v1/courier-rates/4", delete.path)
        assertEquals("courier-delete-001", JSONObject(delete.body.readUtf8()).getString("operation_id"))
    }


    @Test
    fun clearTestDataRequiresExactServerConfirmationAndUsesAdminRoute() = runBlocking {
        sessionToken = "admin-token"
        server.enqueue(MockResponse().setResponseCode(200).setBody("""{"ok":true,"counts":{"Sales":3,"Sale Items":5}}"""))
        withContext(Dispatchers.IO) { api.clearTestData("DELETE ALL TEST DATA") }
        val request = server.takeRequest()
        assertEquals("POST", request.method)
        assertEquals("/api/v1/admin/clear-test-data", request.path)
        assertEquals("Bearer admin-token", request.getHeader("Authorization"))
        assertEquals("DELETE ALL TEST DATA", JSONObject(request.body.readUtf8()).getString("confirmation"))
    }

    @Test
    fun clearTestDataServerDenialIsNotBypassedByClient() = runBlocking {
        sessionToken = "staff-token"
        server.enqueue(MockResponse().setResponseCode(403).setBody("""{"error":"Administrator access required."}"""))
        val failure = runCatching { withContext(Dispatchers.IO) { api.clearTestData("DELETE ALL TEST DATA") } }.exceptionOrNull()
        assertTrue(failure is ApiException)
        assertEquals(403, (failure as ApiException).statusCode)
    }

}
