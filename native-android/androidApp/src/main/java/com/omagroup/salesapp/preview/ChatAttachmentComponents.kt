package com.omagroup.salesapp.preview

import android.graphics.BitmapFactory
import android.media.MediaPlayer
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

@Composable
internal fun ChatPhotoPreview(api: OmaApi, messageId: Int) {
    var bitmap by remember(messageId) { mutableStateOf<android.graphics.Bitmap?>(null) }
    var failed by remember(messageId) { mutableStateOf(false) }
    LaunchedEffect(messageId) {
        try {
            val bytes = withContext(Dispatchers.IO) { api.chatAttachmentBytes(messageId) }
            bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
            failed = bitmap == null
        } catch (_: Exception) {
            failed = true
        }
    }
    if (bitmap != null) {
        Image(
            bitmap = bitmap!!.asImageBitmap(),
            contentDescription = "Chat photo",
            modifier = Modifier.fillMaxWidth().heightIn(max = 260.dp),
            contentScale = ContentScale.Fit
        )
    } else if (failed) {
        Text("Photo unavailable or expired.", color = MaterialTheme.colorScheme.onSurfaceVariant)
    } else {
        Text("Loading photo…", color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
internal fun ChatAudioPlayer(api: OmaApi, messageId: Int, filename: String?) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var player by remember(messageId) { mutableStateOf<MediaPlayer?>(null) }
    var playing by remember(messageId) { mutableStateOf(false) }
    var loading by remember(messageId) { mutableStateOf(false) }
    var error by remember(messageId) { mutableStateOf<String?>(null) }

    DisposableEffect(messageId) {
        onDispose { runCatching { player?.release() }; player = null }
    }

    Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
        Button(
            onClick = {
                if (player?.isPlaying == true) {
                    player?.pause()
                    playing = false
                } else if (player != null) {
                    player?.start()
                    playing = true
                } else {
                    loading = true
                    scope.launch {
                        try {
                            val bytes = withContext(Dispatchers.IO) { api.chatAudioBytes(messageId) }
                            val file = File(context.cacheDir, "chat-audio-$messageId.m4a")
                            withContext(Dispatchers.IO) { file.writeBytes(bytes) }
                            val media = MediaPlayer().apply {
                                setDataSource(file.absolutePath)
                                prepare()
                            }
                            media.setOnCompletionListener { playing = false }
                            player = media
                            media.start()
                            playing = true
                        } catch (exception: Exception) {
                            error = exception.message ?: "Voice note could not be played."
                        } finally {
                            loading = false
                        }
                    }
                }
            },
            enabled = !loading
        ) {
            Text(if (loading) "Loading voice note…" else if (playing) "Pause voice note" else "Play voice note")
        }
        Text(filename ?: "Voice message")
        error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
    }
}
