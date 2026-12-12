package com.omagroup.salesapp.preview

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class NativeShippingApiContractJvmTest {
    private val context: Context = ApplicationProvider.getApplicationContext()
    private val server = MockWebServer()
    private lateinit var api: OmaApi

    @Before
    fun setUp() {
        server.start()


        val apiBaseUrl = server.url("/api").toString().removeSuffix("/")
        api = OmaApi(context, apiBaseUrl, tokenProvider = { "shipping-contract-token" })
    }

    @After
    fun tearDown() {

        server.shutdown()
    }

    @Test
    fun batchCreationSendsLockedManifestAndPerItemDiscounts() {
        server.enqueue(
            MockResponse().setHeader("Content-Type", "application/json")
                .setBody("""{"id":8,"name":"December Air","status":"In Transit","transport_mode":"air","sale_ids":[19]}""")
        )
        val discounts = JSONObject().put("801", "15")
        val result = api.createBatch("December Air", "air", "fragile goods", listOf(19), discounts, "batch-operation-001")
        val request = server.takeRequest()
        val body = JSONObject(request.body.readUtf8())

        assertEquals("POST", request.method)
        assertEquals("/api/v1/batches", request.path)
        assertEquals("Bearer shipping-contract-token", request.getHeader("Authorization"))
        assertEquals("batch-operation-001", body.getString("operation_id"))
        assertEquals("air", body.getString("transport_mode"))
        assertEquals(19, body.getJSONArray("sale_ids").getInt(0))
        assertEquals("15", body.getJSONObject("shared_space_discounts").getString("801"))
        assertEquals(8, result.getInt("id"))
    }

    @Test
    fun batchArrivalAndShippingSettlementUseSeparateIdempotentEndpoints() {
        server.enqueue(MockResponse().setHeader("Content-Type", "application/json").setBody("""{"id":8,"status":"Arrived - Awaiting Shipping Payment"}"""))
        server.enqueue(MockResponse().setHeader("Content-Type", "application/json").setBody("""{"id":19,"shipping_payment_settled":true}"""))

        api.arriveBatch(8, "arrive-operation-001")
        api.settleShipping(19, "settle-operation-001")

        val arrival = server.takeRequest()
        val settlement = server.takeRequest()
        assertEquals("/api/v1/batches/8/arrive", arrival.path)
        assertEquals("arrive-operation-001", JSONObject(arrival.body.readUtf8()).getString("operation_id"))
        assertEquals("/api/v1/sales/19/settle-shipping", settlement.path)
        assertEquals("settle-operation-001", JSONObject(settlement.body.readUtf8()).getString("operation_id"))
    }

    @Test
    fun normalSensitiveAndExpressAirRatesRemainDistinctServerRateTypes() {
        server.enqueue(MockResponse().setHeader("Content-Type", "application/json").setBody("""{"id":1,"month":"2026-12-01","rate_type":"normal","rate_per_kg":1200}"""))
        server.enqueue(MockResponse().setHeader("Content-Type", "application/json").setBody("""{"id":2,"month":"2026-12-01","rate_type":"express","rate_per_kg":1800}"""))

        api.createMonthlyAirRate("normal", "1200", "normal-rate-op-001")
        api.createMonthlyAirRate("express", "1800", "express-rate-op-001")

        val normal = server.takeRequest()
        val express = server.takeRequest()
        assertEquals("/api/v1/monthly-air-rates", normal.path)
        assertEquals("normal", JSONObject(normal.body.readUtf8()).getString("rate_type"))
        assertEquals("/api/v1/monthly-air-rates", express.path)
        assertEquals("express", JSONObject(express.body.readUtf8()).getString("rate_type"))
    }

    @Test
    fun lockedManifestRejectionIsSurfacedWithoutRetryingAsSuccess() {
        server.enqueue(
            MockResponse().setResponseCode(400)
                .setHeader("Content-Type", "application/json")
                .setBody("""{"error":"Shipment contents are locked when the batch is created."}""")
        )
        val failure = try {
            api.createBatch("Locked batch", "sea", "", listOf(19), JSONObject(), "locked-manifest-operation")
            throw AssertionError("Expected locked-manifest rejection")
        } catch (error: ApiException) {
            error
        }
        assertEquals(400, failure.statusCode)
        assertTrue(failure.message!!.contains("locked"))
        val request = server.takeRequest()
        assertEquals("/api/v1/batches", request.path)
    }

}
