package com.omagroup.salesapp.preview

import android.Manifest
import android.media.MediaRecorder
import android.net.Uri
import android.util.Base64
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.DisposableEffect
import java.io.File

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

@Composable
internal fun TeamChatPage(
    api: OmaApi,
    user: JSONObject,
    runTask: (String?, suspend () -> Unit) -> Unit
) {
    val context = LocalContext.current
    val annieEngine = remember(context) { NativeAnnieEngine.get(context) }
    var messages by remember { mutableStateOf(JSONArray()) }
    var draft by remember { mutableStateOf("") }
    var replyTo by remember { mutableStateOf<JSONObject?>(null) }
    var editingId by remember { mutableStateOf<Int?>(null) }
    var editingText by remember { mutableStateOf("") }
    var loadError by remember { mutableStateOf<String?>(null) }
    var loading by remember { mutableStateOf(true) }

    var recorder by remember { mutableStateOf<MediaRecorder?>(null) }
    var recordingFile by remember { mutableStateOf<File?>(null) }
    var mediaError by remember { mutableStateOf<String?>(null) }

    suspend fun refresh() {
        try {
            val latest = withContext(Dispatchers.IO) { api.chatMessages(100) }
            messages = latest
            loadError = null
        } catch (error: Exception) {
            loadError = error.message ?: "Team chat is temporarily unavailable."
        } finally {
            loading = false
        }
    }

    fun startVoiceRecording() {
        try {
            val file = File(context.cacheDir, "oma-chat-${UUID.randomUUID()}.m4a")
            val active = MediaRecorder(context)
            active.setAudioSource(MediaRecorder.AudioSource.MIC)
            active.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            active.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            active.setAudioEncodingBitRate(96000)
            active.setAudioSamplingRate(44100)
            active.setOutputFile(file.absolutePath)
            active.prepare()
            active.start()
            recorder = active
            recordingFile = file
            mediaError = null
        } catch (error: Exception) {
            recorder?.release()
            recorder = null
            mediaError = error.message ?: "Microphone could not start."
        }
    }

    fun stopVoiceRecordingAndSend() {
        val active = recorder ?: return
        val file = recordingFile
        var validRecording = true
        try {
            active.stop()
        } catch (_: Exception) {
            validRecording = false
            mediaError = "Voice note was too short. Record for at least one second."
        } finally {
            active.release()
            recorder = null
            recordingFile = null
        }
        if (!validRecording) {
            file?.delete()
            return
        }
        if (file != null && file.exists() && file.length() > 0) {
            runTask("Voice note sent") {
                try {
                    val bytes = withContext(Dispatchers.IO) { file.readBytes() }
                    if (bytes.size > 8 * 1024 * 1024) throw IllegalArgumentException("Voice recording exceeds the 8 MB limit.")
                    withContext(Dispatchers.IO) {
                        api.sendChatMessage(
                            draft.trim(), UUID.randomUUID().toString(),
                            audioBase64 = Base64.encodeToString(bytes, Base64.NO_WRAP),
                            audioFilename = file.name,
                            audioMimeType = "audio/mp4"
                        )
                    }
                    draft = ""
                    refresh()
                    mediaError = null
                } finally {
                    file.delete()
                }
            }
        }
    }

    val photoPicker = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri: Uri? ->
        if (uri != null) {
            runTask("Photo sent") {
                val bytes = withContext(Dispatchers.IO) {
                    context.contentResolver.openInputStream(uri)?.use { it.readBytes() }
                        ?: throw IllegalArgumentException("Could not read the selected photo.")
                }
                if (bytes.size > 12 * 1024 * 1024) throw IllegalArgumentException("Photo exceeds the 12 MB upload limit.")
                withContext(Dispatchers.IO) {
                    api.sendChatMessage(
                        draft.trim(), UUID.randomUUID().toString(),
                        attachmentBase64 = Base64.encodeToString(bytes, Base64.NO_WRAP),
                        attachmentFilename = "chat-photo.jpg"
                    )
                }
                draft = ""
                refresh()
            }
        }
    }

    val microphonePermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) startVoiceRecording() else mediaError = "Microphone permission is needed to record a voice note."
    }

    DisposableEffect(Unit) {
        onDispose { runCatching { recorder?.stop() }; recorder?.release(); recorder = null }
    }


    LaunchedEffect(Unit) {
        refresh()
        while (true) {
            delay(5000)
            refresh()
        }
    }

    val currentUserId = user.optInt("id")
    val canWrite = api.writesAllowed()

    Column(
        modifier = Modifier.fillMaxSize().padding(horizontal = 14.dp, vertical = 10.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        Text("Team chat", fontSize = 22.sp, fontWeight = FontWeight.Bold)
        Text(
            "Staff conversations and @Annie business questions. Messages sync with the Oma team.",
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            fontSize = 11.sp
        )
        if (!canWrite) {
            Text(
                "READ-ONLY PREVIEW · Sending, editing and reactions are disabled on production.",
                color = MaterialTheme.colorScheme.error,
                fontSize = 10.sp
            )
        }
        if (loadError != null) {
            Text(loadError!!, color = MaterialTheme.colorScheme.error, fontSize = 11.sp)
            TextButton(onClick = { runTask(null) { refresh() } }) { Text("Retry") }
        }
        if (loading && messages.length() == 0) {
            Text("Loading team conversations…", color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        LazyColumn(
            modifier = Modifier.weight(1f).fillMaxWidth(),
            verticalArrangement = Arrangement.spacedBy(8.dp),
            reverseLayout = false
        ) {
            if (messages.length() >= 100) {
                item {
                    TextButton(onClick = {
                        runTask(null) {
                            val oldestId = messages.optJSONObject(0)?.optInt("id") ?: return@runTask
                            val older = withContext(Dispatchers.IO) { api.chatMessages(100, oldestId) }
                            val merged = JSONArray()
                            val seen = mutableSetOf<Int>()
                            for (index in 0 until older.length()) {
                                val item = older.optJSONObject(index) ?: continue
                                if (seen.add(item.optInt("id"))) merged.put(item)
                            }
                            for (index in 0 until messages.length()) {
                                val item = messages.optJSONObject(index) ?: continue
                                if (seen.add(item.optInt("id"))) merged.put(item)
                            }
                            messages = merged
                        }
                    }) { Text("Load earlier messages") }
                }
            }
            items((0 until messages.length()).mapNotNull { messages.optJSONObject(it) }, key = { it.optInt("id") }) { message ->
                val id = message.optInt("id")
                val senderId = message.optInt("sender_user_id")
                val isMine = senderId == currentUserId
                val isBot = message.optBoolean("sender_is_bot")
                val deleted = message.optBoolean("deleted")
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = if (isMine) Arrangement.End else Arrangement.Start
                ) {
                    Card(
                        modifier = Modifier.fillMaxWidth(0.94f),
                        shape = RoundedCornerShape(
                            topStart = 18.dp,
                            topEnd = 18.dp,
                            bottomEnd = if (isMine) 5.dp else 18.dp,
                            bottomStart = if (isMine) 18.dp else 5.dp
                        ),
                        colors = CardDefaults.cardColors(
                            containerColor = when {
                                isMine -> MaterialTheme.colorScheme.primaryContainer
                                isBot -> MaterialTheme.colorScheme.secondaryContainer
                                else -> MaterialTheme.colorScheme.surface
                            }
                        )
                    ) {
                    Column(
                        Modifier.fillMaxWidth().padding(horizontal = 13.dp, vertical = 10.dp),
                        verticalArrangement = Arrangement.spacedBy(5.dp)
                    ) {
                        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            Text(
                                displayUsername(message.optString("sender_username", "Team member")),
                                fontWeight = FontWeight.Bold,
                                color = if (isBot) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface,
                                fontSize = 12.sp
                            )
                            val senderRole = message.optString("sender_role")
                                .ifBlank { if (isMine) user.optString("role") else "" }
                            val senderIsAdmin = message.optBoolean("sender_is_admin") ||
                                (isMine && user.optBoolean("is_admin")) ||
                                senderRole.equals("admin", true)
                            val senderIsPrimaryAdmin = message.optBoolean("sender_is_primary_admin") ||
                                (isMine && user.optBoolean("is_primary_admin"))
                            if (senderRole.isNotBlank() || senderIsAdmin || senderIsPrimaryAdmin) {
                                UserRoleBadge(
                                    role = senderRole,
                                    isAdmin = senderIsAdmin,
                                    isPrimaryAdmin = senderIsPrimaryAdmin
                                )
                            }
                            if (message.optBoolean("edited")) {
                                Text("edited", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 9.sp)
                            }
                        }
                        message.optJSONObject("reply_to")?.let { quoted ->
                            Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceVariant)) {
                                Column(Modifier.fillMaxWidth().padding(7.dp)) {
                                    Text("Reply to ${displayUsername(quoted.optString("sender_username", "message"))}", fontWeight = FontWeight.SemiBold, fontSize = 10.sp)
                                    Text(quoted.optString("content").ifBlank { "Message unavailable" }, fontSize = 10.sp, maxLines = 2)
                                }
                            }
                        }
                        Text(
                            if (deleted) "Message deleted" else message.optString("content"),
                            fontSize = 13.sp,
                            color = MaterialTheme.colorScheme.onSurface
                        )
                        if (!deleted && message.optString("attachment_url").isNotBlank()) {
                            ChatPhotoPreview(api, id)
                        }
                        if (!deleted && message.optBoolean("has_audio")) {
                            ChatAudioPlayer(api, id, message.optString("audio_filename").ifBlank { null })
                        }
                        val reactions = message.optJSONObject("reactions") ?: JSONObject()
                        val mine = message.optJSONArray("my_reactions") ?: JSONArray()
                        Row(horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                            listOf("👍", "❤️", "😂").forEach { emoji ->
                                val count = reactions.optInt(emoji)
                                val selected = (0 until mine.length()).any { mine.optString(it) == emoji }
                                TextButton(
                                    onClick = {
                                        runTask(null) {
                                            withContext(Dispatchers.IO) {
                                                api.reactChatMessage(id, emoji, add = !selected)
                                            }
                                            refresh()
                                        }
                                    },
                                    enabled = canWrite && !deleted
                                ) { Text("$emoji ${if (count > 0) count else ""}", fontSize = 10.sp) }
                            }
                            TextButton(
                                onClick = { replyTo = JSONObject(message.toString()); editingId = null },
                                enabled = canWrite && !deleted
                            ) { Text("Reply", fontSize = 10.sp) }
                            if (isMine && !deleted) {
                                TextButton(onClick = {
                                    editingId = id
                                    editingText = message.optString("content")
                                    replyTo = null
                                }, enabled = canWrite) { Text("Edit", fontSize = 10.sp) }
                            }
                            if ((isMine || user.optBoolean("is_admin")) && !deleted) {
                                TextButton(
                                    onClick = {
                                        runTask("Message deleted") {
                                            withContext(Dispatchers.IO) { api.deleteChatMessage(id) }
                                            refresh()
                                        }
                                    },
                                    enabled = canWrite
                                ) { Text("Delete", fontSize = 10.sp) }
                            }
                        }
                        if (editingId == id) {
                            OutlinedTextField(
                                value = editingText,
                                onValueChange = { editingText = it },
                                modifier = Modifier.fillMaxWidth(),
                                label = { Text("Edit message") }
                            )
                            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                Button(onClick = {
                                    runTask("Message updated") {
                                        withContext(Dispatchers.IO) { api.updateChatMessage(id, editingText) }
                                        editingId = null
                                        editingText = ""
                                        refresh()
                                    }
                                }, enabled = canWrite && editingText.isNotBlank()) { Text("Save") }
                                TextButton(onClick = { editingId = null; editingText = "" }) { Text("Cancel") }
                            }
                        }
                    }
                    }
                }
            }
        }
        replyTo?.let { quoted ->
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                Text("Replying to ${displayUsername(quoted.optString("sender_username", "team member"))}", fontSize = 11.sp)
                TextButton(onClick = { replyTo = null }) { Text("Cancel") }
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            TextButton(onClick = { photoPicker.launch("image/*") }, enabled = canWrite && recorder == null) {
                Text("Attach photo")
            }
            TextButton(
                onClick = {
                    if (recorder == null) {
                        if (!NativePermissionPolicy.shouldRequestMicrophone(context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == android.content.pm.PackageManager.PERMISSION_GRANTED)) {
                            startVoiceRecording()
                        } else {
                            microphonePermission.launch(Manifest.permission.RECORD_AUDIO)
                        }
                    } else {
                        stopVoiceRecordingAndSend()
                    }
                },
                enabled = canWrite
            ) { Text(if (recorder == null) "Record voice" else "Stop & send voice") }
        }
        mediaError?.let { Text(it, color = MaterialTheme.colorScheme.error, fontSize = 10.sp) }
        OutlinedTextField(
            value = draft,
            onValueChange = { draft = it },
            modifier = Modifier.fillMaxWidth(),
            minLines = 2,
            maxLines = 4,
            enabled = canWrite,
            label = { Text("Message the team") },
            supportingText = { Text("Use @Annie for business questions. Photos and voice notes can be sent above.") }
        )
        Button(
            onClick = {
                val message = draft.trim()
                val replyId = replyTo?.optInt("id")?.takeIf { it > 0 }
                val operationId = UUID.randomUUID().toString()
                val asksAnnie = Regex("(?<![A-Za-z0-9_])@annie\\b", RegexOption.IGNORE_CASE).containsMatchIn(message)
                val question = message.replace(Regex("(?<![A-Za-z0-9_])@annie\\b", RegexOption.IGNORE_CASE), "").trim()
                runTask(if (asksAnnie) "Question sent to Annie" else "Message sent") {
                    val posted = withContext(Dispatchers.IO) {
                        api.sendChatMessage(message, operationId, localAnnie = asksAnnie, replyToId = replyId)
                    }
                    draft = ""
                    replyTo = null
                    refresh()
                    if (asksAnnie) {
                        val questionId = posted.optInt("id")
                        if (questionId > 0) {
                            try {
                                val snapshot = withContext(Dispatchers.IO) {
                                    api.annieBusinessContext(question).optJSONObject("context") ?: JSONObject()
                                }
                                val answer = annieEngine.answer(question, snapshot)
                                withContext(Dispatchers.IO) { api.saveLocalAnnieReply(questionId, answer) }
                            } catch (_: Exception) {
                                // The deterministic server-side Annie remains the safe fallback
                                // when the local model is absent, unsupported, or out of memory.
                                withContext(Dispatchers.IO) { api.fallbackAnnieAnswer(questionId) }
                            }
                            refresh()
                        }
                    }
                }
            },
            enabled = canWrite && draft.isNotBlank() && draft.length <= 4000,
            modifier = Modifier.fillMaxWidth()
        ) { Text("Send message") }
    }
}
