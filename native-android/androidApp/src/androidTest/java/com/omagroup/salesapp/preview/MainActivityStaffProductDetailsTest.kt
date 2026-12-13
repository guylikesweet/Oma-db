package com.omagroup.salesapp.preview

import android.content.Context
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.After
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class MainActivityStaffProductDetailsTest {
    private val context: Context = ApplicationProvider.getApplicationContext()
    private val server = MockWebServer()

    @get:Rule
    val composeRule = createAndroidComposeRule<MainActivity>()

    init {
        server.start()
        val apiBaseUrl = server.url("/api").toString().removeSuffix("/")
        fun enqueue(body: String) {
            server.enqueue(MockResponse().setResponseCode(200)
                .setHeader("Content-Type", "application/json").setBody(body))
        }
        enqueue("""{"id":8,"username":"ui.staff","role":"staff","is_admin":false,"is_active":true}""")
        enqueue("""{"sales_today":0,"profit_today":0,"pending_shipments":0,"shipping_owed":0,"low_stock_count":0,"batches_in_transit":0,"sync_exceptions":0,"sales_last_30_days":{"values":[]},"journey_counts":{}}""")
        enqueue("[]")
        val product = """{"id":12,"name":"Staff-visible product","sku":"STAFF-12","stock":8,"selling_price":3500,"has_image":false,"length_cm":10,"width_cm":20,"height_cm":30,"actual_weight_kg":2,"cbm":0.006,"volumetric_kg":1.2,"supplier_cost":900,"inbound_shipping_cost":100,"cost":1000,"markup_percent":40}"""
        enqueue("[$product]")
        enqueue("[$product]")
        enqueue("[]")
        TokenVault.clear(context)
        TokenVault.save(context, "ui-staff-navigation-token")
        OmaApiProvider.testFactory = { appContext -> OmaApi(appContext, apiBaseUrl) }
    }

    @After
    fun tearDown() {
        OmaApiProvider.testFactory = null
        TokenVault.clear(context)
        server.shutdown()
    }

    @Test
    fun staffCanSeeOperationalProductDetailsButNeverInternalCosting() {
        composeRule.waitUntil(timeoutMillis = 20_000) {
            composeRule.onAllNodesWithText("Your business, at a glance")
                .fetchSemanticsNodes().isNotEmpty()
        }
        composeRule.onNodeWithTag("nav_products").performClick()
        composeRule.onNodeWithText("Staff-visible product").assertIsDisplayed()
        composeRule.onNodeWithText("View product details").performScrollTo().performClick()

        composeRule.onNodeWithText("SKU").assertIsDisplayed()
        composeRule.onNodeWithText("Selling price").assertIsDisplayed()
        composeRule.onNodeWithText("Volumetric weight").assertIsDisplayed()
        assertTrue(composeRule.onAllNodesWithText("Internal costing · administrator only").fetchSemanticsNodes().isEmpty())
        assertTrue(composeRule.onAllNodesWithText("Supplier cost").fetchSemanticsNodes().isEmpty())
        assertTrue(composeRule.onAllNodesWithText("Landed cost").fetchSemanticsNodes().isEmpty())
    }
}
