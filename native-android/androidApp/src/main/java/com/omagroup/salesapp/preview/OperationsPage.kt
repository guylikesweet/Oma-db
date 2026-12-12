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
    initialBatchID: Int? = null
) {
    var section by remember { mutableStateOf(initialSection ?: "shipping") }
    LaunchedEffect(initialSection) {
        if (!initialSection.isNullOrBlank()) section = initialSection
    }
    Column(Modifier.fillMaxSize()) {
        Row(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 4.dp),
            horizontalArrangement = Arrangement.spacedBy(6.dp)
        ) {
            listOf("shipping" to "Shipping", "delivery" to "Deliveries", "chat" to "Team chat", "offline" to "Offline", "resources" to "Resources").forEach { (key, label) ->
                TextButton(onClick = { section = key }) {
                    Text(
                        if (section == key) "✓ $label" else label,
                        color = if (section == key) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant,
                        fontWeight = if (section == key) FontWeight.Bold else FontWeight.Normal
                    )
                }
            }
        }
        when (section) {
            "delivery" -> DeliveryPage(api, user, runTask)
            "chat" -> TeamChatPage(api, user, runTask)
            "offline" -> OfflineSyncPage(api, user, runTask)
            "resources" -> AnnieResourcesPage(runTask)
            else -> ShippingPage(api, user, runTask, initialBatchID)
        }
    }
}
