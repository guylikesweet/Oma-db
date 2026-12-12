package com.omagroup.salesapp.preview

import org.junit.Assert.assertTrue
import org.junit.Test

class NativeAccessibilityPolicyTest {
    @Test
    fun lightThemeTextColorsMeetWcagAaNormalTextContrast() {
        val white = 0xFFFFFFFF.toInt()
        val canvas = 0xFFF5F8F6.toInt()
        assertTrue(NativeAccessibilityPolicy.meetsNormalTextContrast(NativeBrandPalette.ORANGE_TEXT_LIGHT, white))
        assertTrue(NativeAccessibilityPolicy.meetsNormalTextContrast(NativeBrandPalette.MUTED_TEXT_LIGHT, white))
        assertTrue(NativeAccessibilityPolicy.meetsNormalTextContrast(NativeBrandPalette.MUTED_TEXT_LIGHT, canvas))
        val green = 0xFF08734A.toInt()
        assertTrue(NativeAccessibilityPolicy.meetsNormalTextContrast(NativeBrandPalette.DASHBOARD_LABEL_ON_GREEN, green))
    }

    @Test
    fun darkThemeOrangeTextMeetsWcagAaNormalTextContrast() {
        val darkBackground = 0xFF101713.toInt()
        assertTrue(NativeAccessibilityPolicy.meetsNormalTextContrast(NativeBrandPalette.ORANGE_TEXT_DARK, darkBackground))
    }

    @Test
    fun contrastRatioIsSymmetricAndUsesTheWcagFormula() {
        val black = 0xFF000000.toInt()
        val white = 0xFFFFFFFF.toInt()
        assertTrue(kotlin.math.abs(NativeAccessibilityPolicy.contrastRatio(black, white) - 21.0) < 0.001)
        assertTrue(kotlin.math.abs(NativeAccessibilityPolicy.contrastRatio(white, black) - 21.0) < 0.001)
    }
}
