package com.omagroup.salesapp.preview

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

@Composable
internal fun AnniePrivatePage(api: OmaApi) {
    val messages = remember { mutableStateListOf<JSONObject>() }
    var draft by remember { mutableStateOf("") }
    var loading by remember { mutableStateOf(true) }
    var sending by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var pendingTeamMemo by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()

    LaunchedEffect(api) {
        try {
            val rows = withContext(Dispatchers.IO) { api.anniePrivateMessages() }
            messages.clear()
            for (index in 0 until rows.length()) rows.optJSONObject(index)?.let { messages.add(it) }
            error = null
        } catch (failure: Exception) {
            error = failure.message ?: "Could not load the private Annie conversation."
        } finally { loading = false }
    }

    fun sendMessage() {
        val content = draft.trim()
        if (content.isEmpty() || sending) return
        sending = true
        error = null
        scope.launch {
            try {
                val response = withContext(Dispatchers.IO) { api.sendAnniePrivateMessage(content) }
                response.optJSONObject("admin_message")?.let { messages.add(it) }
                response.optJSONObject("assistant_message")?.let { messages.add(it) }
                draft = ""
            } catch (failure: Exception) {
                error = failure.message ?: "Annie could not receive the message. Your draft is still here."
            } finally { sending = false }
        }
    }

    fun sendTeamMemo(content: String) {
        if (sending) return
        sending = true
        error = null
        scope.launch {
            try {
                val response = withContext(Dispatchers.IO) { api.sendAnnieMemoToTeam(content) }
                response.optJSONObject("private_message")?.let { messages.add(it) }
                pendingTeamMemo = null
            } catch (failure: Exception) {
                error = failure.message ?: "The team memo was not sent."
            } finally { sending = false }
        }
    }

    Column(Modifier.fillMaxSize().padding(12.dp), verticalArrangement = Arrangement.spacedBy(9.dp)) {
        Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.primaryContainer)) {
            Column(Modifier.fillMaxWidth().padding(12.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text("Annie · Private PA", fontWeight = FontWeight.Bold, color = MaterialTheme.colorScheme.onPrimaryContainer)
                Text(
                    "Private to the primary admin. Team memos are only posted after you review and approve them.",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onPrimaryContainer
                )
            }
        }
        if (error != null) Text(error!!, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall)
        if (loading) {
            Spacer(Modifier.height(12.dp))
            CircularProgressIndicator(Modifier.align(Alignment.CenterHorizontally))
        } else {
            LazyColumn(Modifier.weight(1f).fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                items(messages) { message ->
                    val fromAdmin = message.optString("sender") == "admin"
                    val content = message.optString("content")
                    val teamDraft = !fromAdmin && message.optBoolean("is_team_draft")
                    Card(
                        modifier = Modifier.fillMaxWidth(),
                        shape = RoundedCornerShape(16.dp),
                        colors = CardDefaults.cardColors(containerColor = if (fromAdmin) MaterialTheme.colorScheme.primaryContainer else MaterialTheme.colorScheme.surfaceVariant)
                    ) {
                        Column(Modifier.fillMaxWidth().padding(12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            Text(if (fromAdmin) "You" else "Annie", fontWeight = FontWeight.Bold, style = MaterialTheme.typography.labelMedium)
                            Text(content, style = MaterialTheme.typography.bodyMedium)
                            if (teamDraft) {
                                Button(onClick = {
                                    val marker = content.indexOf("TEAM MEMO")
                                    pendingTeamMemo = if (marker >= 0) content.substring(marker).trim() else content
                                }, enabled = !sending) { Text("Review & Send to Team") }
                            }
                        }
                    }
                }
            }
        }
        OutlinedTextField(
            value = draft, onValueChange = { draft = it }, modifier = Modifier.fillMaxWidth(),
            label = { Text("Message your private assistant") }, minLines = 2, maxLines = 5,
            enabled = !sending,
        )
        Button(onClick = { sendMessage() }, enabled = !sending && draft.isNotBlank(), modifier = Modifier.fillMaxWidth()) {
            if (sending) CircularProgressIndicator() else Text("Send to Annie")
        }
    }

    pendingTeamMemo?.let { memo ->
        AlertDialog(
            onDismissRequest = { if (!sending) pendingTeamMemo = null },
            title = { Text("Send memo to the whole team?") },
            text = { Text(memo) },
            confirmButton = { TextButton(onClick = { sendTeamMemo(memo) }, enabled = !sending) { Text("Send to Team") } },
            dismissButton = { TextButton(onClick = { pendingTeamMemo = null }, enabled = !sending) { Text("Keep private") } },
        )
    }
}
