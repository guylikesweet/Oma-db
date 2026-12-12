package com.omagroup.salesapp.preview

import androidx.compose.material3.MaterialTheme
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class LoginScreenComposeJvmTest {
    @get:Rule
    val composeRule = createComposeRule()

    @Test
    fun loginFieldsHaveVisibleLabelsAndSubmitOnlyWhenBothAreFilled() {
        var submittedUsername: String? = null
        var submittedPassword: String? = null
        composeRule.setContent {
            MaterialTheme {
                LoginScreen(
                    loading = false,
                    error = null,
                    biometricAvailable = false,
                    onBiometric = {},
                    onLogin = { username, password ->
                        submittedUsername = username
                        submittedPassword = password
                    },
                )
            }
        }

        composeRule.onNodeWithText("Staff username").assertIsDisplayed().performTextInput("operator")
        composeRule.onNodeWithText("Password").assertIsDisplayed().performTextInput("secure-pass-123")
        composeRule.onNodeWithText("Sign in").assertIsEnabled().performClick()
        composeRule.runOnIdle {
            assertEquals("operator", submittedUsername)
            assertEquals("secure-pass-123", submittedPassword)
        }
    }

    @Test
    fun loginButtonIsDisabledUntilUsernameAndPasswordAreBothPresent() {
        composeRule.setContent {
            MaterialTheme {
                LoginScreen(false, null, false, {}, { _, _ -> })
            }
        }
        composeRule.onNodeWithText("Sign in").assertIsNotEnabled()
        composeRule.onNodeWithText("Staff username").performTextInput("operator")
        composeRule.onNodeWithText("Sign in").assertIsNotEnabled()
        composeRule.onNodeWithText("Password").performTextInput("secure-pass-123")
        composeRule.onNodeWithText("Sign in").assertIsEnabled()
    }
}
