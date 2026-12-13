package com.omagroup.salesapp.preview

import android.graphics.BitmapFactory
import android.util.Base64
import androidx.compose.foundation.Image
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.produceState
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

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
    if (image != null) {
        Image(
            bitmap = image,
            contentDescription = contentDescription,
            modifier = modifier,
            contentScale = ContentScale.Fit
        )
    } else {
        Text(
            text = "OmaBuy",
            modifier = modifier,
            color = MaterialTheme.colorScheme.primary,
            fontSize = 24.sp,
            fontWeight = FontWeight.ExtraBold
        )
    }
}
