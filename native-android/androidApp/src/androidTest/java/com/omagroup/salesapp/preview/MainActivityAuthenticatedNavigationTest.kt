package com.omagroup.salesapp.preview

import android.content.Context
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.After
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class MainActivityAuthenticatedNavigationTest {
    private val context: Context = ApplicationProvider.getApplicationContext()
    private val server = MockWebServer()

    init {
        server.start()
        // Resolve the host URL on the instrumentation thread, not from the
        // MainActivity UI-thread factory (Android StrictMode blocks reverse DNS there).
        val apiBaseUrl = server.url("/api").toString().removeSuffix("/")
        enqueueAuthenticatedScreenFixtures()
        TokenVault.clear(context)
        TokenVault.save(context, "ui-navigation-token")
        OmaApiProvider.testFactory = { appContext ->
            OmaApi(appContext, apiBaseUrl)
        }
    }

    @get:Rule
    val composeRule = createAndroidComposeRule<MainActivity>()

    private fun enqueue(body: String, code: Int = 200) {
        server.enqueue(MockResponse().setResponseCode(code).setHeader("Content-Type", "application/json").setBody(body))
    }

    private fun enqueueAuthenticatedScreenFixtures() {
        enqueue("""{"id":7,"username":"ui.admin","role":"admin","is_admin":true,"is_active":true}""")
        enqueue("""{"sales_today":12500,"profit_today":3200,"pending_shipments":2,"shipping_owed":4500,"low_stock_count":1,"batches_in_transit":3,"sync_exceptions":0,"sales_last_30_days":{"values":[1000,2500,3000]},"journey_counts":{"new":2,"packed":1}}""")
        enqueue("""[{"id":91,"order_id":"TEST-ORDER-001","customer_name":"Ada Customer","customer_phone":"08000000000","subtotal_amount":12500,"payment_status":"Paid","sale_date":"2026-12-10","journey_label":"New"}]""")
        enqueue("""[{"id":11,"name":"Test product","sku":"SKU-11","stock":4,"selling_price":2500,"has_image":false}]""")
        enqueue("""[{"id":91,"order_id":"TEST-ORDER-001","customer_name":"Ada Customer","customer_phone":"08000000000","subtotal_amount":12500,"payment_status":"Paid","sale_date":"2026-12-10","journey_label":"New"}]""")
        enqueue("""[{"id":11,"name":"Test product","sku":"SKU-11","stock":4,"selling_price":2500,"has_image":false}]""")
        enqueue("""{"totals":{"subtotal":12500,"estimated_shipping":0,"actual_shipping":0,"total":12500},"sales":[],"start_date":"2026-11-10","end_date":"2026-12-10"}""")
        enqueue("[]") // operations: sales
        enqueue("[]") // operations: batches
        enqueue("[]") // operations: monthly sea rates
        enqueue("[]") // operations: monthly air rates
        enqueue("[]") // deliveries: ready sales
        enqueue("[]") // deliveries: consolidation suggestions
        enqueue("[]") // deliveries: existing deliveries
    }

    @After
    fun tearDown() {
        OmaApiProvider.testFactory = null
        TokenVault.clear(context)
        server.shutdown()
    }

    @Test
    fun authenticatedStaffCanOpenDashboardProductsSalesAndReports() {
        composeRule.waitUntil(timeoutMillis = 20_000) {
            composeRule.onAllNodesWithText("Your business, at a glance").fetchSemanticsNodes().isNotEmpty()
        }
        composeRule.onNodeWithText("SALES TODAY").assertIsDisplayed()
        composeRule.onNodeWithText("₦12,500").assertIsDisplayed()

        composeRule.onNodeWithTag("nav_products").performClick()
        composeRule.onNodeWithText("Catalogue and inventory levels").assertIsDisplayed()
        composeRule.onNodeWithText("Test product").assertIsDisplayed()
        composeRule.onNodeWithText("SKU: SKU-11 · In stock: 4").assertIsDisplayed()

        composeRule.onNodeWithTag("nav_sales").performClick()
        composeRule.onNodeWithText("Orders and recent transactions").assertIsDisplayed()
        composeRule.onNodeWithText("TEST-ORDER-001 · 2026-12-10").assertIsDisplayed()

        composeRule.onNodeWithTag("nav_reports").performClick()
        composeRule.onNodeWithText("Business reports").assertIsDisplayed()
        composeRule.onNodeWithText("Sales subtotal").assertIsDisplayed()

        composeRule.onNodeWithTag("nav_operations").performClick()
        composeRule.onNodeWithText("Shipping operations").assertIsDisplayed()
        composeRule.onNodeWithText("Deliveries").performClick()
        composeRule.onNodeWithText("Fulfilment & delivery").assertIsDisplayed()
    }
}
