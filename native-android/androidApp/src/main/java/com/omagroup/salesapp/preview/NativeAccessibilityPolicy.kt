package com.omagroup.salesapp.preview

import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow

/**
 * Central Oma visual tokens. The vivid orange/green are reserved for brand
 * moments and accents; accessible darker tones are used for text and controls.
 */
internal object NativeBrandPalette {
    const val PRIMARY: Int = -16749757                 // #006B43
    const val DEEP_GREEN: Int = -16364235              // #064D35
    const val ORANGE_ACCENT: Int = -42465              // #FF5A1F
    const val INK: Int = -15194849                     // #18251F
    const val CANVAS_LIGHT: Int = -525833              // #FFF7F9F7
    const val SURFACE_VARIANT_LIGHT: Int = -1182994    // #FFEDF2EE
    const val OUTLINE_LIGHT: Int = -2497572            // #FFD9E3DC
    const val ORANGE_TEXT_LIGHT: Int = -4638720        // #FFB93800
    const val ORANGE_TEXT_DARK: Int = -30123           // #FFFF8A55
    const val MUTED_TEXT_LIGHT: Int = -11377830        // #FF52635A
    const val DASHBOARD_LABEL_ON_GREEN: Int = -2689053 // #FFD6F7E3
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
