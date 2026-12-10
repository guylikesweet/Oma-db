package com.omagroup.salesapp.preview

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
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
            items((0 until messages.length()).mapNotNull { messages.optJSONObject(it) }, key = { it.optInt("id") }) { message ->
                val id = message.optInt("id")
                val senderId = message.optInt("sender_user_id")
                val isMine = senderId == currentUserId
                val isBot = message.optBoolean("sender_is_bot")
                val deleted = message.optBoolean("deleted")
                Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)) {
                    Column(
                        Modifier.fillMaxWidth().padding(11.dp),
                        verticalArrangement = Arrangement.spacedBy(4.dp)
                    ) {
                        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            Text(
                                message.optString("sender_username", "Team member"),
                                fontWeight = FontWeight.Bold,
                                color = if (isBot) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface,
                                fontSize = 12.sp
                            )
                            if (message.optBoolean("edited")) {
                                Text("edited", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 9.sp)
                            }
                        }
                        message.optJSONObject("reply_to")?.let { quoted ->
                            Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceVariant)) {
                                Column(Modifier.fillMaxWidth().padding(7.dp)) {
                                    Text("Reply to ${quoted.optString("sender_username", "message")}", fontWeight = FontWeight.SemiBold, fontSize = 10.sp)
                                    Text(quoted.optString("content").ifBlank { "Message unavailable" }, fontSize = 10.sp, maxLines = 2)
                                }
                            }
                        }
                        Text(
                            if (deleted) "Message deleted" else message.optString("content"),
                            fontSize = 13.sp,
                            color = MaterialTheme.colorScheme.onSurface
                        )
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
        replyTo?.let { quoted ->
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                Text("Replying to ${quoted.optString("sender_username", "team member")}", fontSize = 11.sp)
                TextButton(onClick = { replyTo = null }) { Text("Cancel") }
            }
        }
        OutlinedTextField(
            value = draft,
            onValueChange = { draft = it },
            modifier = Modifier.fillMaxWidth(),
            minLines = 2,
            maxLines = 4,
            enabled = canWrite,
            label = { Text("Message the team") },
            supportingText = { Text("Use @Annie to ask a business question.") }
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
