package com.omagroup.salesapp.preview

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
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
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import org.json.JSONObject

@Composable
internal fun OperationsPage(
    api: OmaApi,
    user: JSONObject,
    runTask: (String?, suspend () -> Unit) -> Unit,
    initialSection: String? = null,
    initialBatchID: Int? = null,
    onReports: () -> Unit,
    onSettings: () -> Unit,
    onStaff: () -> Unit
) {
    var section by remember { mutableStateOf(initialSection ?: "chat") }
    LaunchedEffect(initialSection) {
        if (!initialSection.isNullOrBlank()) section = initialSection
    }
    Column(Modifier.fillMaxSize()) {
        Text(
            "More tools",
            modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
            style = MaterialTheme.typography.titleLarge,
            fontWeight = FontWeight.Bold
        )
        Text(
            "Team communication, device sync, assistant resources and administration.",
            modifier = Modifier.padding(horizontal = 16.dp),
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            style = MaterialTheme.typography.bodySmall
        )
        Row(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 6.dp),
            horizontalArrangement = Arrangement.spacedBy(2.dp)
        ) {
            (listOf("chat" to "Team chat", "offline" to "Offline sync", "resources" to "Annie resources") + if (user.optBoolean("is_primary_admin")) listOf("private" to "Private Annie") else emptyList()).forEach { (key, label) ->
                TextButton(onClick = { section = key }) {
                    Text(
                        if (section == key) "✓ $label" else label,
                        color = if (section == key) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant,
                        fontWeight = if (section == key) FontWeight.Bold else FontWeight.Normal
                    )
                }
            }
        }
        Row(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 12.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            TextButton(onClick = onReports) { Text("Reports") }
            TextButton(onClick = onSettings) { Text("Settings") }
            if (user.optBoolean("is_admin")) TextButton(onClick = onStaff) { Text("Staff") }
        }
        when (section) {
            "offline" -> OfflineSyncPage(api, user, runTask)
            "resources" -> AnnieResourcesPage(runTask)
            "private" -> if (user.optBoolean("is_primary_admin")) AnniePrivatePage(api) else TeamChatPage(api, user, runTask)
            else -> TeamChatPage(api, user, runTask)
        }
    }
}
