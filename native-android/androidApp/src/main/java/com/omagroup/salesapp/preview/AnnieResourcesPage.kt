package com.omagroup.salesapp.preview

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

@Composable
internal fun AnnieResourcesPage(
    runTask: (String?, suspend () -> Unit) -> Unit
) {
    val context = LocalContext.current
    val engine = remember(context) { NativeAnnieEngine.get(context) }
    var downloaded by remember { mutableStateOf(false) }
    var downloading by remember { mutableStateOf(false) }
    var progress by remember { mutableStateOf(0f) }
    var status by remember { mutableStateOf("Checking local resources…") }
    var partialBytes by remember { mutableStateOf(0L) }

    LaunchedEffect(Unit) {
        runTask(null) {
            downloaded = withContext(Dispatchers.IO) { engine.isModelDownloaded() }
            partialBytes = withContext(Dispatchers.IO) { engine.partialDownloadBytes() }
            status = if (downloaded) "Annie AI is ready on this device." else "Model not installed."
        }
    }

    Column(
        Modifier.padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Text("Download resources", fontSize = 22.sp, fontWeight = FontWeight.Bold)
        Text(
            "Install Annie's Qwen 0.5B model for private, on-device answers. Oma's server supplies the permission-filtered business snapshot; no paid AI provider or web search is used.",
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            fontSize = 12.sp
        )
        Card {
            Column(Modifier.fillMaxWidth().padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("Annie on-device model", fontWeight = FontWeight.Bold)
                Text("Qwen 2.5 0.5B Instruct · GGUF Q4_K_M · approximately 491 MB", fontSize = 11.sp)
                Text(status, color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 11.sp)
                if (downloading || progress > 0f) {
                    LinearProgressIndicator(progress = progress, modifier = Modifier.fillMaxWidth())
                    Text("\${(progress * 100).toInt()}% · \${(progress * 491).toInt()} MB of approximately 491 MB", fontSize = 10.sp)
                }
                if (partialBytes > 0 && !downloaded) {
                    Text("Saved partial download: \${partialBytes / (1024 * 1024)} MB. It will resume from this point.", fontSize = 10.sp)
                }
                if (downloaded) {
                    Text("The model is stored privately in the app's internal storage.", color = MaterialTheme.colorScheme.primary, fontSize = 11.sp)
                } else if (!downloading) {
                    Button(
                        onClick = {
                            downloading = true
                            runTask(null) {
                                try {
                                    engine.downloadModel(
                                        onProgress = { received, total ->
                                            progress = if (total > 0) (received.toFloat() / total).coerceIn(0f, 1f) else 0f
                                        },
                                        onStatus = { status = it }
                                    )
                                } finally {
                                    downloading = false
                                    downloaded = withContext(Dispatchers.IO) { engine.isModelDownloaded() }
                                    partialBytes = withContext(Dispatchers.IO) { engine.partialDownloadBytes() }
                                }
                            }
                        },
                        modifier = Modifier.fillMaxWidth()
                    ) { Text(if (partialBytes > 0) "Resume download" else "Download Annie model") }
                }
                if (downloading) {
                    TextButton(
                        onClick = {
                            engine.pauseDownload()
                            status = "Pausing download and saving progress…"
                        },
                        modifier = Modifier.fillMaxWidth()
                    ) { Text("Pause and save progress") }
                }
            }
        }
        Text(
            "The model is downloaded only when you choose. Interrupted downloads retain their partial file and resume using HTTP Range requests. A GGUF header and minimum file size are checked before installation.",
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            fontSize = 10.sp
        )
    }
}
