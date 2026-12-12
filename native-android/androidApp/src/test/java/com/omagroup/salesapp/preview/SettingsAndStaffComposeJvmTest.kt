package com.omagroup.salesapp.preview

import android.content.Context
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertHasClickAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.test.performScrollToIndex
import androidx.test.core.app.ApplicationProvider
import kotlinx.coroutines.launch
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class SettingsAndStaffComposeJvmTest {
    private val context: Context = ApplicationProvider.getApplicationContext()
    private val server = MockWebServer()
    private lateinit var api: OmaApi
    private val admin = JSONObject().put("id", 7).put("username", "ui.admin").put("role", "admin").put("is_admin", true).put("is_primary_admin", true)

    @get:Rule
    val composeRule = createComposeRule()

    @Before
    fun setUp() {
        server.start()
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                val body = when {
                    request.path?.contains("/settings") == true ->
                        """{"business_name":"Oma Group","business_phone":"08012345678","business_address":"Lagos","shipping_rate_per_kg":1115,"packing_rate_per_kg":100}"""
                    request.path?.contains("/profile") == true ->
                        """{"id":7,"username":"ui.admin","has_profile_photo":false}"""
                    request.path?.contains("/users") == true ->
                        """[{"id":8,"username":"sales-handler","role":"staff","is_admin":false,"is_active":true}]"""
                    else -> "[]"
                }
                return MockResponse().setResponseCode(200).setHeader("Content-Type", "application/json").setBody(body)
            }
        }
        api = OmaApi(context, server.url("/api").toString().removeSuffix("/"), tokenProvider = { "settings-ui-token" })
    }

    @After
    fun tearDown() {
        server.shutdown()
    }

    @Test
    fun settingsScreenShowsBusinessProfileNotificationAndAppearanceControls() {
        composeRule.setContent {
            val scope = rememberCoroutineScope()
            MaterialTheme {
                SettingsPage(
                    api = api,
                    user = admin,
                    runTask = { _, task -> scope.launch { task() } },
                    darkTheme = false,
                    onThemeChanged = {},
                    onStaff = {},
                    onUsernameChanged = {},
                )
            }
        }
        composeRule.waitUntil(timeoutMillis = 10_000) {
            composeRule.onAllNodesWithText("Workspace settings").fetchSemanticsNodes().isNotEmpty()
        }
        // LazyColumn does not compose off-screen rows until they are brought into view.
        // Wait for both initial API requests, then scroll to the loaded settings section.
        composeRule.waitUntil(timeoutMillis = 10_000) { server.requestCount >= 2 }
        // The second request is issued only after settings state has been assigned,
        // but Compose may still need one frame to publish the new lazy-list item.
        composeRule.waitForIdle()
        // The loaded list has heading (0), profile (1), business metric (2),
        // then the admin company-profile section (3). Index scrolling avoids
        // relying on off-screen semantics text matching before lazy composition.
        composeRule.onNodeWithTag("settings_list").performScrollToIndex(2)
        composeRule.onNodeWithText("Current business").assertIsDisplayed()
        composeRule.onNodeWithTag("settings_list").performScrollToIndex(3)
        composeRule.onNodeWithText("Company profile").assertIsDisplayed()
        composeRule.onNodeWithText("Business name").assertIsDisplayed()
        composeRule.onNodeWithTag("settings_list").performScrollToIndex(4)
        composeRule.onNodeWithText("Push notification diagnostics").assertIsDisplayed()
        composeRule.onNodeWithTag("settings_list").performScrollToIndex(5)
        composeRule.onNodeWithText("Appearance").assertIsDisplayed()
        composeRule.onNodeWithContentDescription("Appearance theme").assertIsDisplayed().assertHasClickAction()
        composeRule.onNodeWithTag("settings_list").performScrollToNode(hasText("Manage staff accounts"))
        composeRule.onNodeWithText("Manage staff accounts").assertIsDisplayed()
    }

    @Test
    fun staffManagementShowsMembersAndAuditHistoryForAdmin() {
        composeRule.setContent {
            val scope = rememberCoroutineScope()
            MaterialTheme {
                StaffPage(
                    api = api,
                    user = admin,
                    runTask = { _, task -> scope.launch { task() } },
                )
            }
        }
        composeRule.onNodeWithText("Staff accounts").assertIsDisplayed()
        composeRule.onNodeWithText("Audit log").performClick()
        composeRule.onNodeWithText("Recent administrative activity").assertIsDisplayed()
        composeRule.onNodeWithText("Hide audit").performClick()
        composeRule.onNodeWithTag("staff_list").performScrollToNode(hasText("sales-handler"))
        composeRule.waitUntil(timeoutMillis = 10_000) {
            composeRule.onAllNodesWithText("sales-handler").fetchSemanticsNodes().isNotEmpty()
        }
        composeRule.onNodeWithText("sales-handler").assertIsDisplayed()
    }
}
