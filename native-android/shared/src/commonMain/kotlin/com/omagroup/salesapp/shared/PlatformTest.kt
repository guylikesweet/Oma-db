package com.omagroup.salesapp.shared

import kotlin.test.Test
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class LoginInputValidatorTest {
    @Test
    fun rejectsBlankCredentials() {
        assertFalse(LoginInputValidator.isValid("", "password"))
        assertFalse(LoginInputValidator.isValid("staff", ""))
        assertFalse(LoginInputValidator.isValid(" ", "password"))
    }

    @Test
    fun acceptsNonBlankCredentials() {
        assertTrue(LoginInputValidator.isValid("staff", "password"))
    }
}
