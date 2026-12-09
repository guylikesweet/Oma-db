package com.omagroup.salesapp.preview

import androidx.compose.ui.test.assertExists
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
    fun unauthenticatedLaunchShowsRealStaffLogin() {
        composeRule.waitUntil(timeoutMillis = 5_000) { composeRule.onAllNodesWithText("Welcome back").fetchSemanticsNodes().isNotEmpty() }
        composeRule.onNodeWithText("Welcome back").assertExists()
        composeRule.onNodeWithText("Staff username").assertExists()
        composeRule.onNodeWithText("Sign in").assertExists()
    }
}
