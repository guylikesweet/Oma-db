package com.omagroup.salesapp.preview

import android.content.Context
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onAllNodesWithText
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class MainActivitySmokeTest {
    @get:Rule
    val composeRule = createAndroidComposeRule<MainActivity>()

    @Before
    fun launchFromUnauthenticatedState() {
        // Instrumentation runs can reuse the same emulator/app data between tests
        // and workflow retries. Remove any persisted login before asserting the
        // first-launch experience, then recreate the Activity so its session
        // restoration effect observes the clean state.
        composeRule.activity
            .getSharedPreferences("oma_secure_session", Context.MODE_PRIVATE)
            .edit()
            .clear()
            .commit()
        composeRule.activityRule.scenario.recreate()
        composeRule.waitUntil(timeoutMillis = 15_000) {
            composeRule.onAllNodesWithText("Welcome back").fetchSemanticsNodes().isNotEmpty()
        }
    }

    @Test
    fun loginRequiresBothUsernameAndPassword() {
        composeRule.onNodeWithText("Sign in").assertIsNotEnabled()
        composeRule.onNodeWithText("Staff username").performTextInput("test.staff")
        composeRule.onNodeWithText("Sign in").assertIsNotEnabled()
        composeRule.onNodeWithText("Password").performTextInput("password123")
        composeRule.onNodeWithText("Sign in").assertIsEnabled()
    }

    @Test
    fun unauthenticatedLaunchShowsRealStaffLogin() {
        composeRule.onNodeWithText("Welcome back").assertIsDisplayed()
        composeRule.onNodeWithText("Staff username").assertIsDisplayed()
        composeRule.onNodeWithText("Sign in").assertIsDisplayed()
    }
}
