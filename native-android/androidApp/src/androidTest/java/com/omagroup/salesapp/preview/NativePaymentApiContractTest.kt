package com.omagroup.salesapp.preview

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class NativePaymentApiContractTest {
    private val context: Context = ApplicationProvider.getApplicationContext()
    private val server = MockWebServer()
    private lateinit var api: OmaApi

    @Before
    fun setUp() {
        server.start()
        TokenVault.clear(context)
        TokenVault.save(context, "payment-contract-token")
        api = OmaApi(context, server.url("/api").toString().removeSuffix("/"))
    }

    @After
    fun tearDown() {
        TokenVault.clear(context)
        server.shutdown()
    }

    @Test
    fun paymentLedgerUsesAuthenticatedSaleScopedEndpoint() {
        server.enqueue(
            MockResponse()
                .setHeader("Content-Type", "application/json")
                .setBody("""{"sale_id":19,"order_id":"OMA-19","total":12000,"amount_paid":4000,"outstanding":8000,"minimum_first_payment":5000,"payments":[]}""")
        )

        val result = api.salePayments(19)
        val request = server.takeRequest()

        assertEquals("GET", request.method)
        assertEquals("/api/v1/sales/19/payments", request.path)
        assertEquals("Bearer payment-contract-token", request.getHeader("Authorization"))
        assertEquals(8000.0, result.getDouble("outstanding"), 0.001)
        assertEquals(5000.0, result.getDouble("minimum_first_payment"), 0.001)
    }

    @Test
    fun recordingPaymentRequiresExplicitVerifiedTransferPayload() {
        server.enqueue(
            MockResponse()
                .setResponseCode(201)
                .setHeader("Content-Type", "application/json")
                .setBody("""{"payment":{"id":51,"amount":6000},"amount_paid":6000,"outstanding":6000,"payment_status":"Partially Paid"}""")
        )

        val result = api.recordSalePayment(19, "6000.00", "BANK-REF-001", "SESSION-001", "Checked in bank app")
        val request = server.takeRequest()
        val body = request.body.readUtf8()

        assertEquals("POST", request.method)
        assertEquals("/api/v1/sales/19/payments", request.path)
        assertEquals("Bearer payment-contract-token", request.getHeader("Authorization"))
        assertTrue(body.contains("\"verification_confirmed\":true"))
        assertTrue(body.contains("\"transaction_reference\":\"BANK-REF-001\""))
        assertTrue(body.contains("\"session_id\":\"SESSION-001\""))
        assertEquals("Partially Paid", result.getString("payment_status"))
    }

    @Test
    fun voidPaymentUsesAdminCorrectionEndpointAndReason() {
        server.enqueue(
            MockResponse()
                .setHeader("Content-Type", "application/json")
                .setBody("""{"payment":{"id":51,"void_reason":"Duplicate bank entry corrected"},"amount_paid":0,"outstanding":12000,"payment_status":"Pending"}""")
        )

        val result = api.voidSalePayment(19, 51, "Duplicate bank entry corrected")
        val request = server.takeRequest()
        val body = request.body.readUtf8()

        assertEquals("POST", request.method)
        assertEquals("/api/v1/sales/19/payments/51/void", request.path)
        assertTrue(body.contains("\"reason\":\"Duplicate bank entry corrected\""))
        assertEquals("Pending", result.getString("payment_status"))
    }

    @Test
    fun orderReceiptDownloadsServerGeneratedPdfWithAuthentication() {
        server.enqueue(
            MockResponse().setHeader("Content-Type", "application/pdf").setBody("server-pdf-bytes")
        )
        val bytes = api.saleReceiptPdf(19)
        val request = server.takeRequest()
        assertEquals("GET", request.method)
        assertEquals("/api/v1/sales/19/receipt.pdf", request.path)
        assertEquals("Bearer payment-contract-token", request.getHeader("Authorization"))
        assertEquals("server-pdf-bytes", String(bytes, Charsets.UTF_8))
    }

    @Test
    fun individualPaymentReceiptDownloadsServerGeneratedPng() {
        server.enqueue(
            MockResponse().setHeader("Content-Type", "image/png").setBody("server-png-bytes")
        )
        val bytes = api.paymentReceiptPng(19, 51)
        val request = server.takeRequest()
        assertEquals("GET", request.method)
        assertEquals("/api/v1/sales/19/payments/51/receipt.png", request.path)
        assertEquals("Bearer payment-contract-token", request.getHeader("Authorization"))
        assertEquals("server-png-bytes", String(bytes, Charsets.UTF_8))
    }
}
