package com.omagroup.salesapp.preview

import com.omagroup.salesapp.shared.LoginInputValidator
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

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
