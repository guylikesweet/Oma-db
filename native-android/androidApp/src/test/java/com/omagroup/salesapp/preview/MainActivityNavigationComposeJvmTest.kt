package com.omagroup.salesapp.preview

import androidx.compose.ui.test.assertHasClickAction
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onAllNodesWithContentDescription
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.test.hasText
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import org.junit.After
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.util.concurrent.ConcurrentLinkedQueue
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class MainActivityNavigationComposeJvmTest {
    private val server = MockWebServer()
    private val requestPaths = ConcurrentLinkedQueue<String>()

    init {
        server.start()
        val apiBaseUrl = server.url("/api").toString().removeSuffix("/")
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                requestPaths.add(request.path.orEmpty())
                val body = when {
                    request.path?.contains("auth/me") == true ->
                        """{"id":7,"username":"ui.admin","role":"admin","is_admin":true,"is_active":true}"""
                    request.path?.contains("dashboard") == true ->
                        """{"sales_today":12500,"profit_today":3200,"pending_shipments":2,"shipping_owed":4500,"low_stock_count":1,"batches_in_transit":3,"sync_exceptions":0,"sales_last_30_days":{"values":[1000,2500,3000]},"journey_counts":{"new":2,"packed":1}}"""
                    request.path?.contains("products") == true ->
                        """[{"id":11,"name":"Test product","sku":"SKU-11","stock":4,"selling_price":2500,"has_image":false,"length_cm":10,"width_cm":20,"height_cm":30,"actual_weight_kg":2,"cbm":0.006,"volumetric_kg":1.2,"supplier_cost":500,"inbound_shipping_cost":100,"cost":600,"markup_percent":40}]"""
                    request.path == "/api/v1/sales/91/receipt.pdf" ->
                        "server-generated-receipt-pdf"
                    request.path == "/api/v1/sales/91" ->
                        """{"id":91,"order_id":"TEST-ORDER-001","customer_name":"Ada Customer","customer_phone":"08000000000","customer_address":"Lagos","customer_city":"Lagos","customer_state":"Lagos","subtotal_amount":12500,"amount_paid":12500,"product_balance":0,"payment_status":"Paid","order_status":"New","items":[{"product_id":11,"qty":1,"unit_price":12500}]}"""
                    request.path?.contains("reports") == true ->
                        """{"totals":{"subtotal":12500,"estimated_shipping":0,"actual_shipping":0,"total":12500},"sales":[],"start_date":"2026-11-10","end_date":"2026-12-10"}"""
                    request.path?.contains("sales") == true ->
                        """[{"id":91,"order_id":"TEST-ORDER-001","customer_name":"Ada Customer","customer_phone":"08000000000","subtotal_amount":12500,"payment_status":"Paid","sale_date":"2026-12-10","journey_label":"New"}]"""
                    request.path?.contains("settings") == true ->
                        """{"business_name":"Oma Group","business_phone":"08012345678","business_address":"Lagos","shipping_rate_per_kg":1115,"packing_rate_per_kg":100}"""
                    request.path?.contains("profile") == true ->
                        """{"id":7,"username":"ui.admin","has_profile_photo":false}"""
                    request.path?.contains("users") == true ->
                        """[{"id":8,"username":"sales-handler","role":"staff","is_admin":false,"is_active":true}]"""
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
        composeRule.waitUntil(timeoutMillis = 10_000) {
            composeRule.onAllNodesWithContentDescription("OmaBuy company logo")
                .fetchSemanticsNodes().isNotEmpty()
        }
        composeRule.onNodeWithContentDescription("OmaBuy company logo").assertIsDisplayed()
        listOf(
            "nav_home" to "Overview",
            "nav_sales" to "Sales",
            "nav_customers" to "Customers",
            "nav_products" to "Products",
            "nav_shipping" to "Shipping",
            "nav_deliveries" to "Deliveries",
            "nav_operations" to "More",
        ).forEach { (tag, label) ->
            val node = composeRule.onNodeWithTag(tag)
            node.assertIsDisplayed().assertHasClickAction()
            composeRule.onNodeWithText(label).assertIsDisplayed()
            val heightDp = node.fetchSemanticsNode().size.height / composeRule.density.density
            org.junit.Assert.assertTrue("${label} navigation target is below 48dp: $heightDp", heightDp >= 48f)
        }
    }

    @Test
    fun dashboardAndHeaderUseCapitalizedUsernameAndConsistentAdminBadge() {
        composeRule.waitUntil(timeoutMillis = 20_000) {
            composeRule.onAllNodesWithText("Your business, at a glance").fetchSemanticsNodes().isNotEmpty()
        }
        org.junit.Assert.assertTrue(
            "Capitalized username should appear in the authenticated header and dashboard",
            composeRule.onAllNodesWithText("Ui.admin").fetchSemanticsNodes().size >= 2
        )
        org.junit.Assert.assertTrue(
            "Admin badge should be present in both shared identity locations",
            composeRule.onAllNodesWithContentDescription("ADMIN role badge").fetchSemanticsNodes().size >= 2
        )
    }

    @Test
    fun floatingTeamChatShortcutOpensTheTeamChatWorkspace() {
        composeRule.waitUntil(timeoutMillis = 20_000) {
            composeRule.onAllNodesWithText("Your business, at a glance").fetchSemanticsNodes().isNotEmpty()
        }
        composeRule.onNodeWithContentDescription("Open Team Chat").assertIsDisplayed()
        composeRule.onNodeWithText("Team Chat").assertIsDisplayed()
        composeRule.onNodeWithContentDescription("Open Team Chat").performClick()
        composeRule.onNodeWithText("Close").assertIsDisplayed()
    }

    @Test
    fun settingsAndStaffPagesUseTheSharedUsernameAndRoleIdentity() {
        composeRule.waitUntil(timeoutMillis = 20_000) {
            composeRule.onAllNodesWithText("Your business, at a glance").fetchSemanticsNodes().isNotEmpty()
        }
        composeRule.onNodeWithTag("nav_operations").performClick()
        composeRule.onNodeWithText("Settings").performClick()
        composeRule.waitUntil(timeoutMillis = 10_000) {
            composeRule.onAllNodesWithText("Workspace settings").fetchSemanticsNodes().isNotEmpty()
        }
        org.junit.Assert.assertTrue(
            "Profile should use the capitalized username",
            composeRule.onAllNodesWithText("Ui.admin").fetchSemanticsNodes().isNotEmpty()
        )
        org.junit.Assert.assertTrue(
            "Profile should show the shared admin badge",
            composeRule.onAllNodesWithContentDescription("ADMIN role badge").fetchSemanticsNodes().isNotEmpty()
        )
        composeRule.onNodeWithTag("nav_operations").performClick()
        composeRule.onNodeWithText("Staff").performClick()
        composeRule.waitUntil(timeoutMillis = 10_000) {
            composeRule.onAllNodesWithText("Staff accounts").fetchSemanticsNodes().isNotEmpty()
        }
        composeRule.onNodeWithText("Sales-handler").performScrollTo().assertIsDisplayed()
        composeRule.onNodeWithContentDescription("STAFF role badge").assertIsDisplayed()
    }

    @Test
    fun saleDetailsExposeReceiptActionsAndLoadServerGeneratedPrintPdf() {
        composeRule.waitUntil(timeoutMillis = 20_000) {
            composeRule.onAllNodesWithText("Your business, at a glance").fetchSemanticsNodes().isNotEmpty()
        }
        composeRule.onNodeWithTag("nav_sales").performClick()
        composeRule.waitUntil(timeoutMillis = 10_000) {
            composeRule.onAllNodesWithText("TEST-ORDER-001 · 2026-12-10").fetchSemanticsNodes().isNotEmpty()
        }
        composeRule.onNodeWithText("View order details").performScrollTo().assertIsDisplayed().performClick()
        composeRule.waitUntil(timeoutMillis = 10_000) {
            composeRule.onAllNodesWithText("Order details").fetchSemanticsNodes().isNotEmpty()
        }
        composeRule.onNodeWithText("Order details").performScrollTo().assertIsDisplayed()
        composeRule.waitUntil(timeoutMillis = 5_000) {
            composeRule.onAllNodesWithText("Print receipt").fetchSemanticsNodes().isNotEmpty()
        }
        // Scroll the target itself, then reacquire it: scrolling can replace
        // LazyColumn semantics nodes, so reusing a pre-scroll node is unsafe.
        composeRule.onNodeWithText("Print receipt").performScrollTo()
        composeRule.waitForIdle()
        composeRule.onNodeWithText("Print receipt").assertIsDisplayed().performClick()
        composeRule.waitUntil(timeoutMillis = 5_000) {
            composeRule.onAllNodesWithText("Sale receipt").fetchSemanticsNodes().isNotEmpty()
        }
        composeRule.waitUntil(timeoutMillis = 5_000) {
            requestPaths.any { it.endsWith("/v1/sales/91/receipt.pdf") } ||
                composeRule.onAllNodesWithContentDescription("Receipt preparation error").fetchSemanticsNodes().isNotEmpty()
        }
        org.junit.Assert.assertTrue(
            "Receipt dialog opened but the PDF endpoint was not requested. Requests: ${requestPaths.joinToString()}",
            requestPaths.any { it.endsWith("/v1/sales/91/receipt.pdf") }
        )
        composeRule.waitUntil(timeoutMillis = 10_000) {
            composeRule.onAllNodesWithText("Your server-generated PDF receipt is ready. It uses the same verified receipt details as the photo versions.")
                .fetchSemanticsNodes().isNotEmpty() ||
                composeRule.onAllNodesWithContentDescription("Receipt preparation error").fetchSemanticsNodes().isNotEmpty()
        }
        val receiptError = composeRule.onAllNodesWithContentDescription("Receipt preparation error")
            .fetchSemanticsNodes().firstOrNull()?.config?.toString()
        org.junit.Assert.assertTrue(
            "Receipt PDF request completed without a ready state. Error: ${receiptError ?: "none"}; requests: ${requestPaths.joinToString()}",
            composeRule.onAllNodesWithText("Your server-generated PDF receipt is ready. It uses the same verified receipt details as the photo versions.")
                .fetchSemanticsNodes().isNotEmpty()
        )
        composeRule.onNodeWithContentDescription("Print receipt").assertIsDisplayed()
        composeRule.onNodeWithText("Share").assertIsDisplayed()
        org.junit.Assert.assertTrue(
            "Receipt PDF endpoint was not requested. Requests: ${requestPaths.joinToString()}",
            requestPaths.any { it.endsWith("/v1/sales/91/receipt.pdf") }
        )
    }

    @Test
    fun dedicatedShippingAndDeliveryDestinationsAreReachable() {
        composeRule.waitUntil(timeoutMillis = 20_000) {
            composeRule.onAllNodesWithText("Your business, at a glance").fetchSemanticsNodes().isNotEmpty()
        }
        composeRule.onNodeWithTag("nav_shipping").performClick()
        composeRule.onNodeWithText("Shipping operations").assertIsDisplayed()
        composeRule.onNodeWithTag("nav_deliveries").performClick()
        composeRule.onNodeWithText("Fulfilment & delivery").assertIsDisplayed()
        composeRule.onNodeWithTag("nav_operations").performClick()
        composeRule.onNodeWithText("More tools").assertIsDisplayed()
        composeRule.onNodeWithText("Reports").assertIsDisplayed()
        composeRule.onNodeWithText("Settings").assertIsDisplayed()
        composeRule.onNodeWithText("Staff").assertIsDisplayed()
    }

    @Test
    fun authenticatedAdminCanOpenDashboardProductsSalesAndReports() {
        composeRule.waitUntil(timeoutMillis = 20_000) {
            composeRule.onAllNodesWithText("Your business, at a glance").fetchSemanticsNodes().isNotEmpty()
        }
        // The dashboard heading is composed before its asynchronous metrics.
        // Wait for the server-backed metric as well instead of racing the load.
        composeRule.waitUntil(timeoutMillis = 10_000) {
            composeRule.onAllNodesWithText("SALES TODAY").fetchSemanticsNodes().isNotEmpty() &&
                composeRule.onAllNodesWithText("₦12,500").fetchSemanticsNodes().isNotEmpty()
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
        composeRule.onNodeWithText("View product details").performScrollTo().assertHasClickAction().performClick()
        composeRule.waitUntil(timeoutMillis = 5_000) {
            composeRule.onAllNodesWithText("Dimensions").fetchSemanticsNodes().isNotEmpty()
        }
        composeRule.onNodeWithText("Dimensions").performScrollTo().assertIsDisplayed()
        composeRule.onNodeWithText("Actual weight").performScrollTo().assertIsDisplayed()
        composeRule.onNodeWithText("Close").performClick()
        composeRule.onNodeWithTag("nav_sales").performClick()
        composeRule.onNodeWithText("Orders and recent transactions").assertIsDisplayed()
        composeRule.onNodeWithText("TEST-ORDER-001 · 2026-12-10").assertIsDisplayed()
        composeRule.onNodeWithTag("nav_operations").performClick()
        composeRule.onNodeWithText("Reports").performClick()
        composeRule.onNodeWithText("Business reports").assertIsDisplayed()
        // Wait for the initial report request to finish before triggering the
        // explicit refresh; the button is disabled and relabelled while loading.
        composeRule.waitUntil(timeoutMillis = 10_000) {
            composeRule.onAllNodesWithText("Apply date range").fetchSemanticsNodes().isNotEmpty()
        }
        composeRule.onNodeWithTag("reports_list").performScrollToNode(hasText("Apply date range"))
        composeRule.onNodeWithText("Apply date range").assertIsDisplayed().performClick()
        composeRule.waitUntil(timeoutMillis = 10_000) {
            requestPaths.any { it.contains("/v1/reports/sales") }
        }
        org.junit.Assert.assertTrue(
            "Reports screen did not request the sales report. Requests observed: ${requestPaths.joinToString()}",
            requestPaths.any { it.contains("/v1/reports/sales") }
        )
        // The request is recorded before its response is parsed. The report
        // metrics are below the date-range card in a LazyColumn and may not be
        // composed until the list is scrolled to them.
        composeRule.waitUntil(timeoutMillis = 10_000) {
            composeRule.onAllNodesWithTag("reports_error").fetchSemanticsNodes().isNotEmpty() ||
                requestPaths.count { it.contains("/v1/reports/sales") } >= 2
        }
        composeRule.onNodeWithTag("reports_list").performScrollToNode(hasText("Sales subtotal"))
        composeRule.waitUntil(timeoutMillis = 10_000) {
            composeRule.onAllNodesWithText("Sales subtotal").fetchSemanticsNodes().isNotEmpty()
        }
        composeRule.onNodeWithText("Sales subtotal").assertIsDisplayed()
    }

    @Test
    fun preorderSaleLineExposesManualSharedSpaceEligibilityControl() {
        composeRule.waitUntil(timeoutMillis = 20_000) {
            composeRule.onAllNodesWithText("Your business, at a glance").fetchSemanticsNodes().isNotEmpty()
        }
        composeRule.onNodeWithTag("nav_sales").performClick()
        composeRule.onNodeWithText("New sale").performScrollTo().performClick()
        composeRule.onNodeWithText("Product").performScrollTo().performClick()
        composeRule.onNodeWithText("Test product").performClick()
        composeRule.onNodeWithText("Add item to sale").performScrollTo().performClick()
        composeRule.onNodeWithTag("shared_space_eligible_0").performScrollTo().assertIsDisplayed().assertHasClickAction()
        composeRule.onNodeWithText("Eligible for shared-space shipping discount").performScrollTo().assertIsDisplayed()
        composeRule.onNodeWithText("Tick only after manually confirming the item meets the 20% interior/usable-space rule. OmaSales does not measure packed CBM.").performScrollTo().assertIsDisplayed()
    }


    @Test
    fun customerDirectoryShowsSearchableCustomerAndOrderHistory() {
        composeRule.waitUntil(timeoutMillis = 20_000) {
            composeRule.onAllNodesWithText("Your business, at a glance").fetchSemanticsNodes().isNotEmpty()
        }
        composeRule.onNodeWithTag("nav_customers").performClick()
        composeRule.waitUntil(timeoutMillis = 10_000) {
            composeRule.onAllNodesWithText("Ada Customer").fetchSemanticsNodes().isNotEmpty()
        }
        composeRule.onNodeWithText("Customer directory").assertIsDisplayed()
        composeRule.onNodeWithText("08000000000").assertIsDisplayed()
        composeRule.onNodeWithText("TEST-ORDER-001", substring = true).assertIsDisplayed()
    }


}
