package com.omagroup.salesapp.preview

import org.junit.Assert.assertTrue
import org.junit.Test

class NativeAccessibilityPolicyTest {
    @Test
    fun lightBrandTextAndPrimaryColorsMeetWcagAaNormalTextContrast() {
        val white = 0xFFFFFFFF.toInt()
        val canvas = NativeBrandPalette.CANVAS_LIGHT
        assertTrue(
            "Oma primary green must remain readable on white",
            NativeAccessibilityPolicy.meetsNormalTextContrast(NativeBrandPalette.PRIMARY, white)
        )
        assertTrue(
            "Oma primary green must remain readable on the app canvas",
            NativeAccessibilityPolicy.meetsNormalTextContrast(NativeBrandPalette.PRIMARY, canvas)
        )
        assertTrue(
            "Oma orange text must remain readable on white",
            NativeAccessibilityPolicy.meetsNormalTextContrast(NativeBrandPalette.ORANGE_TEXT_LIGHT, white)
        )
        assertTrue(
            "Muted text must remain readable on white",
            NativeAccessibilityPolicy.meetsNormalTextContrast(NativeBrandPalette.MUTED_TEXT_LIGHT, white)
        )
        assertTrue(
            "Muted text must remain readable on the app canvas",
            NativeAccessibilityPolicy.meetsNormalTextContrast(NativeBrandPalette.MUTED_TEXT_LIGHT, canvas)
        )
        assertTrue(
            "Dashboard label must remain readable on the deep green hero",
            NativeAccessibilityPolicy.meetsNormalTextContrast(
                NativeBrandPalette.DASHBOARD_LABEL_ON_GREEN,
                NativeBrandPalette.DEEP_GREEN
            )
        )
    }

    @Test
    fun darkThemeOrangeTextMeetsWcagAaNormalTextContrast() {
        val darkBackground = 0xFF101713.toInt()
        assertTrue(
            NativeAccessibilityPolicy.meetsNormalTextContrast(
                NativeBrandPalette.ORANGE_TEXT_DARK,
                darkBackground
            )
        )
    }

    @Test
    fun contrastRatioIsSymmetricAndUsesTheWcagFormula() {
        val black = 0xFF000000.toInt()
        val white = 0xFFFFFFFF.toInt()
        assertTrue(kotlin.math.abs(NativeAccessibilityPolicy.contrastRatio(black, white) - 21.0) < 0.001)
        assertTrue(kotlin.math.abs(NativeAccessibilityPolicy.contrastRatio(white, black) - 21.0) < 0.001)
    }
}

class UserIdentityFormattingTest {
    @org.junit.Test
    fun displayNameCapitalizesOnlyTheFirstCharacter() {
        org.junit.Assert.assertEquals("Francis", displayUsername("francis"))
        org.junit.Assert.assertEquals("Ui.admin", displayUsername("ui.admin"))
        org.junit.Assert.assertEquals("Élodie", displayUsername("élodie"))
        org.junit.Assert.assertEquals("", displayUsername("   "))
        org.junit.Assert.assertEquals("ALREADY", displayUsername("ALREADY"))
    }

    @org.junit.Test
    fun administratorRoleDetectionHonoursRoleAndExplicitFlags() {
        org.junit.Assert.assertTrue(isAdminIdentity("admin", false, false))
        org.junit.Assert.assertTrue(isAdminIdentity("staff", true, false))
        org.junit.Assert.assertTrue(isAdminIdentity("staff", false, true))
        org.junit.Assert.assertFalse(isAdminIdentity("staff", false, false))
    }
}
