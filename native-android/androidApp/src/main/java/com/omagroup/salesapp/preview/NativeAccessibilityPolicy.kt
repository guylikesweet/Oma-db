package com.omagroup.salesapp.preview

import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow

internal object NativeBrandPalette {
    const val ORANGE_TEXT_LIGHT: Int = 0xFF9A4308
    const val ORANGE_TEXT_DARK: Int = 0xFFFFB36F
    const val MUTED_TEXT_LIGHT: Int = 0xFF5F6D64
    const val DASHBOARD_LABEL_ON_GREEN: Int = 0xFFD8EDE2
}

internal object NativeAccessibilityPolicy {
    private fun linearChannel(argb: Int, shift: Int): Double {
        val channel = ((argb shr shift) and 0xFF) / 255.0
        return if (channel <= 0.04045) channel / 12.92 else ((channel + 0.055) / 1.055).pow(2.4)
    }

    fun contrastRatio(foreground: Int, background: Int): Double {
        fun luminance(color: Int): Double =
            0.2126 * linearChannel(color, 16) +
                0.7152 * linearChannel(color, 8) +
                0.0722 * linearChannel(color, 0)
        val first = luminance(foreground)
        val second = luminance(background)
        return (max(first, second) + 0.05) / (min(first, second) + 0.05)
    }

    fun meetsNormalTextContrast(foreground: Int, background: Int): Boolean =
        contrastRatio(foreground, background) >= 4.5
}
