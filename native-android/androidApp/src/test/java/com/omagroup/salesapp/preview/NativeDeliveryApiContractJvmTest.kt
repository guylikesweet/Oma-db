package com.omagroup.salesapp.preview

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class NativeDeliveryApiContractJvmTest {
    private val context: Context = ApplicationProvider.getApplicationContext()
    private val server = MockWebServer()
    private lateinit var api: OmaApi

    @Before
    fun setUp() {
        server.start()


        api = OmaApi(context, server.url("/api").toString().removeSuffix("/"), tokenProvider = { "delivery-contract-token" })
    }

    @After
    fun tearDown() {

        server.shutdown()
    }

    @Test
    fun deliveryCreationSendsSelectedSaleIdsAndStableOperationId() {
        server.enqueue(
            MockResponse().setResponseCode(201).setHeader("Content-Type", "application/json")
                .setBody("""{"id":71,"sale_ids":[19,20],"status":"Pending"}""")
        )

        val result = api.createDelivery(
            listOf(19, 20), "dispatch", "12 Market Road, Lagos", "Handle with care",
            "Courier One", "08012345678", "delivery-create-operation-071"
        )
        val request = server.takeRequest()
        val body = JSONObject(request.body.readUtf8())

        assertEquals("POST", request.method)
        assertEquals("/api/v1/deliveries", request.path)
        assertEquals("Bearer delivery-contract-token", request.getHeader("Authorization"))
        assertEquals("delivery-create-operation-071", body.getString("operation_id"))
        assertEquals(2, body.getJSONArray("sale_ids").length())
        assertEquals(19, body.getJSONArray("sale_ids").getInt(0))
        assertEquals("dispatch", body.getString("method"))
        assertEquals("12 Market Road, Lagos", body.getString("delivery_address"))
        assertEquals(71, result.getInt("id"))
    }

    @Test
    fun deliveryStatusUpdateCarriesProofAndHistoryFields() {
        server.enqueue(
            MockResponse().setHeader("Content-Type", "application/json")
                .setBody("""{"id":71,"status":"Delivered"}""")
        )

        api.updateDeliveryStatus(
            71, "Delivered", "delivery-status-operation-071",
            "Courier One", "08012345678", "Recipient One",
            "POD-2026-071", "", "Recipient confirmed receipt"
        )
        val request = server.takeRequest()
        val body = JSONObject(request.body.readUtf8())

        assertEquals("POST", request.method)
        assertEquals("/api/v1/deliveries/71/status", request.path)
        assertEquals("delivery-status-operation-071", body.getString("operation_id"))
        assertEquals("Delivered", body.getString("status"))
        assertEquals("Recipient One", body.getString("recipient_name"))
        assertEquals("POD-2026-071", body.getString("proof_reference"))
        assertEquals("Recipient confirmed receipt", body.getString("history_note"))
    }

    @Test
    fun deliveryLabelPreparationAndPdfUseServerGeneratedDocument() {
        server.enqueue(
            MockResponse().setHeader("Content-Type", "application/json")
                .setBody("""{"delivery_id":71,"label_ready":true}""")
        )
        server.enqueue(
            MockResponse().setHeader("Content-Type", "application/pdf").setBody("delivery-label-pdf")
        )

        api.prepareDeliveryLabel(71, "2.5", "30x20x15 cm", "Fragile", "delivery-label-operation-071")
        val prepared = server.takeRequest()
        val payload = JSONObject(prepared.body.readUtf8())
        val pdf = api.deliveryLabelPdf(71)
        val download = server.takeRequest()

        assertEquals("/api/v1/deliveries/71/label", prepared.path)
        assertEquals("delivery-label-operation-071", payload.getString("operation_id"))
        assertEquals("2.5", payload.getString("package_weight_kg"))
        assertEquals("GET", download.method)
        assertEquals("/api/v1/deliveries/71/label.pdf", download.path)
        assertEquals("delivery-label-pdf", String(pdf, Charsets.UTF_8))
    }

    @Test
    fun deliverySuggestionQueueIsReadOnlyAndAuthenticated() {
        server.enqueue(
            MockResponse().setHeader("Content-Type", "application/json")
                .setBody("""[{"customer_phone":"08012345678","sale_ids":[19,20]}]""")
        )

        val suggestions = api.deliverySuggestions()
        val request = server.takeRequest()

        assertEquals("GET", request.method)
        assertEquals("/api/v1/deliveries/suggestions", request.path)
        assertEquals("Bearer delivery-contract-token", request.getHeader("Authorization"))
        assertEquals(1, suggestions.length())
        assertTrue(suggestions.getJSONObject(0).getJSONArray("sale_ids").length() == 2)
    }

    @Test
    fun deliveredStatusWithoutProofIsSurfacedAsValidationFailure() {
        server.enqueue(
            MockResponse().setResponseCode(400)
                .setHeader("Content-Type", "application/json")
                .setBody("""{"error":"Proof of delivery reference is required to confirm delivery."}""")
        )
        val failure = try {
            api.updateDeliveryStatus(
                71, "Delivered", "delivery-missing-proof-operation",
                "Courier One", "08012345678", "", "", "", "Attempted completion without proof"
            )
            throw AssertionError("Expected proof-of-delivery validation failure")
        } catch (error: ApiException) {
            error
        }
        assertEquals(400, failure.statusCode)
        assertTrue(failure.message!!.contains("Proof of delivery"))
        val request = server.takeRequest()
        assertEquals("/api/v1/deliveries/71/status", request.path)
    }

}
