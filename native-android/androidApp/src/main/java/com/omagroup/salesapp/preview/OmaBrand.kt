package com.omagroup.salesapp.preview

import android.graphics.BitmapFactory
import android.util.Base64
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.Typography
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.ui.graphics.Color
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.unit.dp
import androidx.compose.runtime.Composable
import androidx.compose.runtime.produceState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * Single source of truth for Oma's accessible interface palette.
 * The supplied logo retains its original vivid orange and green; interactive
 * text and controls use darker companion tones that meet WCAG AA contrast.
 */
internal object NativeBrandPalette {
    const val PRIMARY: Int = -16749757                 // #FF006B43
    const val DEEP_GREEN: Int = -16364235              // #FF064D35
    const val ORANGE_ACCENT: Int = -42465              // #FFFF5A1F
    const val INK: Int = -15194849                     // #FF18251F
    const val CANVAS_LIGHT: Int = -525833              // #FFF7F9F7
    const val SURFACE_VARIANT_LIGHT: Int = -1182994    // #FFEDF2EE
    const val OUTLINE_LIGHT: Int = -2497572            // #FFD9E3DC
    const val ORANGE_TEXT_LIGHT: Int = -4638720        // #FFB93800
    const val ORANGE_TEXT_DARK: Int = -30123           // #FFFF8A55
    const val MUTED_TEXT_LIGHT: Int = -11377830        // #FF52635A
    const val DASHBOARD_LABEL_ON_GREEN: Int = -2689053 // #FFD6F7E3
}

internal object OmaDesignTokens {
    val cardShape = RoundedCornerShape(20.dp)
    val navigationIconShape = RoundedCornerShape(12.dp)
    val fieldShape = RoundedCornerShape(14.dp)
    val screenPadding = 18.dp
    val sectionSpacing = 14.dp
    val controlMinHeight = 48.dp
    val floatingActionInset = 20.dp
}

private val OmaTypography = Typography(
    headlineLarge = TextStyle(fontSize = 30.sp, lineHeight = 36.sp, fontWeight = FontWeight.Bold, letterSpacing = (-0.4).sp),
    headlineMedium = TextStyle(fontSize = 25.sp, lineHeight = 31.sp, fontWeight = FontWeight.Bold),
    titleLarge = TextStyle(fontSize = 20.sp, lineHeight = 26.sp, fontWeight = FontWeight.SemiBold),
    titleMedium = TextStyle(fontSize = 16.sp, lineHeight = 22.sp, fontWeight = FontWeight.SemiBold),
    bodyLarge = TextStyle(fontSize = 15.sp, lineHeight = 22.sp),
    bodyMedium = TextStyle(fontSize = 14.sp, lineHeight = 20.sp),
    labelLarge = TextStyle(fontSize = 13.sp, lineHeight = 18.sp, fontWeight = FontWeight.SemiBold)
)

private val OmaShapes = Shapes(
    small = RoundedCornerShape(12.dp),
    medium = RoundedCornerShape(18.dp),
    large = RoundedCornerShape(24.dp)
)

/** Shared light/dark theme applied to every native destination. */
@Composable
internal fun OmaTheme(darkTheme: Boolean, content: @Composable () -> Unit) {
    val scheme = if (darkTheme) darkColorScheme(
        primary = Color(0xFF78D5A7),
        onPrimary = Color(0xFF003824),
        secondary = Color(NativeBrandPalette.ORANGE_TEXT_DARK),
        secondaryContainer = Color(0xFF5A2D1C),
        onSecondaryContainer = Color(0xFFFFDCCB),
        primaryContainer = Color(0xFF174B35),
        onPrimaryContainer = Color(0xFFD8F5E3),
        background = Color(0xFF101713),
        surface = Color(0xFF18221C),
        onSurface = Color(0xFFE5EEE8),
        onSurfaceVariant = Color(0xFFB0BDB5),
        surfaceVariant = Color(0xFF26352C),
        outlineVariant = Color(0xFF405247)
    ) else lightColorScheme(
        primary = Color(NativeBrandPalette.PRIMARY),
        onPrimary = Color.White,
        secondary = Color(NativeBrandPalette.ORANGE_TEXT_LIGHT),
        secondaryContainer = Color(0xFFFFE8DD),
        onSecondaryContainer = Color(0xFF762900),
        primaryContainer = Color(0xFFDDF4E6),
        onPrimaryContainer = Color(NativeBrandPalette.DEEP_GREEN),
        background = Color(NativeBrandPalette.CANVAS_LIGHT),
        surface = Color.White,
        onSurface = Color(NativeBrandPalette.INK),
        onSurfaceVariant = Color(NativeBrandPalette.MUTED_TEXT_LIGHT),
        surfaceVariant = Color(NativeBrandPalette.SURFACE_VARIANT_LIGHT),
        outlineVariant = Color(NativeBrandPalette.OUTLINE_LIGHT)
    )
    MaterialTheme(
        colorScheme = scheme,
        typography = OmaTypography,
        shapes = OmaShapes,
        content = content
    )
}

/**
 * Shared OmaSales brand treatment. The original long OmaBuy wordmark is kept
 * as the supplied transparent PNG and decoded once for the lifetime of the
 * composition; it is never recreated from text or approximated with a glyph.
 */
@Composable
internal fun OmaBrandLogo(
    modifier: Modifier = Modifier,
    contentDescription: String = "OmaBuy company logo"
) {
    val context = LocalContext.current
    val logo = produceState<androidx.compose.ui.graphics.ImageBitmap?>(
        initialValue = null,
        key1 = context
    ) {
        value = withContext(Dispatchers.IO) {
            runCatching {
                val encoded = context.assets.open("oma_logo_base64.txt")
                    .bufferedReader()
                    .use { it.readText() }
                val bytes = Base64.decode(encoded, Base64.DEFAULT)
                BitmapFactory.decodeByteArray(bytes, 0, bytes.size)?.asImageBitmap()
            }.getOrNull()
        }
    }

    val image = logo.value
    Box(modifier = modifier, contentAlignment = Alignment.Center) {
        if (image != null) {
            Image(
                bitmap = image,
                contentDescription = contentDescription,
                modifier = Modifier.fillMaxSize(),
                contentScale = ContentScale.Fit
            )
        } else {
            Text(
                text = "OmaBuy",
                color = MaterialTheme.colorScheme.primary,
                fontSize = 24.sp,
                fontWeight = FontWeight.ExtraBold
            )
        }
    }
}
