package com.omagroup.salesapp.preview

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class NativePaymentApiContractJvmTest {
    private val context: Context = ApplicationProvider.getApplicationContext()
    private val server = MockWebServer()
    private lateinit var api: OmaApi

    @Before
    fun setUp() {
        server.start()


        api = OmaApi(context, server.url("/api").toString().removeSuffix("/"), tokenProvider = { "payment-contract-token" })
    }

    @After
    fun tearDown() {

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
    fun orderReceiptSupportsServerGeneratedPngAndJpgPhotos() {
        server.enqueue(MockResponse().setHeader("Content-Type", "image/png").setBody("server-png"))
        server.enqueue(MockResponse().setHeader("Content-Type", "image/jpeg").setBody("server-jpg"))

        assertEquals("server-png", String(api.saleReceiptImage(19, "png"), Charsets.UTF_8))
        assertEquals("server-jpg", String(api.saleReceiptImage(19, "jpg"), Charsets.UTF_8))

        val pngRequest = server.takeRequest()
        val jpgRequest = server.takeRequest()
        assertEquals("/api/v1/sales/19/receipt.png", pngRequest.path)
        assertEquals("/api/v1/sales/19/receipt.jpg", jpgRequest.path)
        assertEquals("Bearer payment-contract-token", pngRequest.getHeader("Authorization"))
        assertEquals("Bearer payment-contract-token", jpgRequest.getHeader("Authorization"))
    }

    @Test
    fun orderReceiptRejectsUnsupportedImageFormatBeforeNetworkRequest() {
        val failure = runCatching { api.saleReceiptImage(19, "svg") }.exceptionOrNull()
        assertTrue(failure is IllegalArgumentException)
        assertEquals(0, server.requestCount)
    }

    @Test
    fun blockedReceiptPreservesServerPaymentEligibilityMessage() {
        server.enqueue(
            MockResponse().setResponseCode(400)
                .setHeader("Content-Type", "application/json")
                .setBody("""{"error":"A receipt is available after the first verified payment is recorded."}""")
        )
        val failure = try {
            api.saleReceiptPdf(19)
            throw AssertionError("Expected the unpaid-sale receipt to be refused")
        } catch (error: ApiException) {
            error
        }
        assertEquals(400, failure.statusCode)
        assertEquals("A receipt is available after the first verified payment is recorded.", failure.message)
        assertEquals("/api/v1/sales/19/receipt.pdf", server.takeRequest().path)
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

    @Test
    fun duplicateBankReferenceConflictIsNotReportedAsSuccessfulPayment() {
        server.enqueue(
            MockResponse().setResponseCode(409)
                .setHeader("Content-Type", "application/json")
                .setBody("""{"error":"This transaction reference or session ID has already been used."}""")
        )
        val failure = try {
            api.recordSalePayment(19, "5000.00", "DUPLICATE-REF", "DUPLICATE-SESSION", "Verified")
            throw AssertionError("Expected duplicate-payment conflict")
        } catch (error: ApiException) {
            error
        }
        assertEquals(409, failure.statusCode)
        assertTrue(failure.message!!.contains("already been used"))
        val request = server.takeRequest()
        assertEquals("/api/v1/sales/19/payments", request.path)
    }

}
