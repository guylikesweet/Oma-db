package com.omagroup.salesapp.preview

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onAllNodesWithText
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class MainActivitySmokeTest {
    @get:Rule
    val composeRule = createAndroidComposeRule<MainActivity>()

    @Test
    fun loginRequiresBothUsernameAndPassword() {
        composeRule.waitUntil(timeoutMillis = 5_000) { composeRule.onAllNodesWithText("Welcome back").fetchSemanticsNodes().isNotEmpty() }
        composeRule.onNodeWithText("Sign in").assertIsNotEnabled()
        composeRule.onNodeWithText("Staff username").performTextInput("test.staff")
        composeRule.onNodeWithText("Sign in").assertIsNotEnabled()
        composeRule.onNodeWithText("Password").performTextInput("password123")
        composeRule.onNodeWithText("Sign in").assertIsEnabled()
    }

    @Test
    fun unauthenticatedLaunchShowsRealStaffLogin() {
        composeRule.waitUntil(timeoutMillis = 5_000) { composeRule.onAllNodesWithText("Welcome back").fetchSemanticsNodes().isNotEmpty() }
        composeRule.onNodeWithText("Welcome back").assertIsDisplayed()
        composeRule.onNodeWithText("Staff username").assertIsDisplayed()
        composeRule.onNodeWithText("Sign in").assertIsDisplayed()
    }
}
