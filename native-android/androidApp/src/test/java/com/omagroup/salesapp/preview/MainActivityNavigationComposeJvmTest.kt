package com.omagroup.salesapp.preview

import androidx.compose.ui.test.assertHasClickAction
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import org.junit.After
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class MainActivityNavigationComposeJvmTest {
    private val server = MockWebServer()

    init {
        server.start()
        val apiBaseUrl = server.url("/api").toString().removeSuffix("/")
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                val body = when {
                    request.path?.contains("auth/me") == true ->
                        """{"id":7,"username":"ui.admin","role":"admin","is_admin":true,"is_active":true}"""
                    request.path?.contains("dashboard") == true ->
                        """{"sales_today":12500,"profit_today":3200,"pending_shipments":2,"shipping_owed":4500,"low_stock_count":1,"batches_in_transit":3,"sync_exceptions":0,"sales_last_30_days":{"values":[1000,2500,3000]},"journey_counts":{"new":2,"packed":1}}"""
                    request.path?.contains("products") == true ->
                        """[{"id":11,"name":"Test product","sku":"SKU-11","stock":4,"selling_price":2500,"has_image":false,"length_cm":10,"width_cm":20,"height_cm":30,"actual_weight_kg":2,"cbm":0.006,"volumetric_kg":1.2,"supplier_cost":500,"inbound_shipping_cost":100,"cost":600,"markup_percent":40}]"""
                    request.path?.contains("sales") == true ->
                        """[{"id":91,"order_id":"TEST-ORDER-001","customer_name":"Ada Customer","customer_phone":"08000000000","subtotal_amount":12500,"payment_status":"Paid","sale_date":"2026-12-10","journey_label":"New"}]"""
                    request.path?.contains("settings") == true ->
                        """{"business_name":"Oma Group","business_phone":"08012345678","business_address":"Lagos","shipping_rate_per_kg":1115,"packing_rate_per_kg":100}"""
                    request.path?.contains("profile") == true ->
                        """{"id":7,"username":"ui.admin","has_profile_photo":false}"""
                    request.path?.contains("users") == true ->
                        """[{"id":8,"username":"sales-handler","role":"staff","is_admin":false,"is_active":true}]"""
                    request.path?.contains("reports") == true ->
                        """{"totals":{"subtotal":12500,"estimated_shipping":0,"actual_shipping":0,"total":12500},"sales":[],"start_date":"2026-11-10","end_date":"2026-12-10"}"""
                    else -> "[]"
                }
                return MockResponse().setResponseCode(200).setHeader("Content-Type", "application/json").setBody(body)
            }
        }
        OmaApiProvider.testFactory = { appContext ->
            OmaApi(appContext, apiBaseUrl, tokenProvider = { "ui-navigation-token" })
        }
    }

    @get:Rule
    val composeRule = createAndroidComposeRule<MainActivity>()


    @After
    fun tearDown() {
        OmaApiProvider.testFactory = null
        server.shutdown()
    }

    @Test
    fun primaryNavigationItemsExposeAccessibleLabelsAndClickActions() {
        composeRule.waitUntil(timeoutMillis = 20_000) {
            composeRule.onAllNodesWithText("Your business, at a glance").fetchSemanticsNodes().isNotEmpty()
        }
        listOf("nav_home", "nav_sales", "nav_products", "nav_operations", "nav_reports", "nav_settings").forEach { tag ->
            composeRule.onNodeWithTag(tag).assertIsDisplayed().assertHasClickAction()
        }
    }

    @Test
    fun authenticatedAdminCanOpenDashboardProductsSalesAndReports() {
        composeRule.waitUntil(timeoutMillis = 20_000) {
            composeRule.onAllNodesWithText("Your business, at a glance").fetchSemanticsNodes().isNotEmpty()
        }
        composeRule.onNodeWithText("SALES TODAY").assertIsDisplayed()
        composeRule.onNodeWithText("₦12,500").assertIsDisplayed()
        composeRule.onNodeWithTag("nav_products").performClick()
        composeRule.onNodeWithText("Catalogue and inventory levels").assertIsDisplayed()
        composeRule.waitUntil(timeoutMillis = 10_000) {
            composeRule.onAllNodesWithText("Test product").fetchSemanticsNodes().isNotEmpty()
        }
        composeRule.onNodeWithText("Test product").assertIsDisplayed()
        composeRule.onNodeWithText("SKU: SKU-11 · In stock: 4").performScrollTo().assertIsDisplayed()
        composeRule.onNodeWithText("View product details").performScrollTo().performClick()
        composeRule.onNodeWithText("Volume").assertIsDisplayed()
        composeRule.onNodeWithText("Volumetric weight").assertIsDisplayed()
        composeRule.onNodeWithText("Close").performClick()
        composeRule.onNodeWithTag("nav_sales").performClick()
        composeRule.onNodeWithText("Orders and recent transactions").assertIsDisplayed()
        composeRule.onNodeWithText("TEST-ORDER-001 · 2026-12-10").assertIsDisplayed()
        composeRule.onNodeWithTag("nav_reports").performClick()
        composeRule.onNodeWithText("Business reports").assertIsDisplayed()
        composeRule.onNodeWithText("Sales subtotal").assertIsDisplayed()
    }
    @Test
    fun settingsScreenExposesBusinessProfileNotificationAndAppearanceSections() {
        composeRule.waitUntil(timeoutMillis = 20_000) {
            composeRule.onAllNodesWithText("Your business, at a glance").fetchSemanticsNodes().isNotEmpty()
        }
        composeRule.onNodeWithTag("nav_settings").performClick()
        composeRule.onNodeWithText("Workspace settings").assertIsDisplayed()
        composeRule.waitUntil(timeoutMillis = 10_000) {
            composeRule.onAllNodesWithText("Company profile").fetchSemanticsNodes().isNotEmpty()
        }
        composeRule.onNodeWithText("Company profile").performScrollTo().assertIsDisplayed()
        composeRule.onNodeWithText("Business name").performScrollTo().assertIsDisplayed()
        composeRule.onNodeWithText("Push notification diagnostics").performScrollTo().assertIsDisplayed()
        composeRule.onNodeWithText("Appearance").performScrollTo().assertIsDisplayed()
    }

    @Test
    fun administratorCanOpenStaffManagementAndAuditViews() {
        composeRule.waitUntil(timeoutMillis = 20_000) {
            composeRule.onAllNodesWithText("Your business, at a glance").fetchSemanticsNodes().isNotEmpty()
        }
        composeRule.onNodeWithTag("nav_settings").performClick()
        composeRule.waitUntil(timeoutMillis = 10_000) {
            composeRule.onAllNodesWithText("Manage staff accounts").fetchSemanticsNodes().isNotEmpty()
        }
        composeRule.onNodeWithText("Manage staff accounts").performScrollTo().performClick()
        composeRule.onNodeWithText("Staff accounts").assertIsDisplayed()
        composeRule.onNodeWithText("Create staff account").assertIsDisplayed()
        composeRule.waitUntil(timeoutMillis = 10_000) {
            composeRule.onAllNodesWithText("sales-handler").fetchSemanticsNodes().isNotEmpty()
        }
        composeRule.onNodeWithText("sales-handler").assertIsDisplayed()
        composeRule.onNodeWithText("Audit log").performClick()
        composeRule.onNodeWithText("Recent administrative activity").assertIsDisplayed()
    }

}
