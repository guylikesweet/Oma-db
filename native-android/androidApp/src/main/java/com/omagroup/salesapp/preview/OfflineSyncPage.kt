package com.omagroup.salesapp.preview

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Card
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
import org.json.JSONArray
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.text.DateFormat
import java.util.Date

@Composable
internal fun OfflineSyncPage(
    api: OmaApi,
    user: JSONObject,
    runTask: (String?, suspend () -> Unit) -> Unit
) {
    val context = LocalContext.current
    var pending by remember { mutableStateOf(0) }
    var conflicts by remember { mutableStateOf(0) }
    var cursor by remember { mutableStateOf(0L) }
    var lastSync by remember { mutableStateOf(0L) }
    var changes by remember { mutableStateOf(0) }
    var status by remember { mutableStateOf("Offline data is encrypted on this device.") }
    var queue by remember { mutableStateOf(emptyList<JSONObject>()) }
    var discardOperationId by remember { mutableStateOf<String?>(null) }

    fun reload() {
        val rows = NativeOfflineStore.queue(context)
        queue = (0 until rows.length()).mapNotNull { rows.optJSONObject(it) }
        pending = queue.count { it.optString("status") == "pending" }
        conflicts = queue.count { it.optString("status") == "conflict" || it.optString("status") == "account_mismatch" }
        cursor = NativeOfflineStore.cursor(context, user.optInt("id"))
        lastSync = NativeOfflineStore.lastSync(context, user.optInt("id"))
        changes = NativeOfflineStore.changes(context, user.optInt("id")).length()
    }

    LaunchedEffect(Unit) { reload() }

    LazyColumn(
        Modifier.fillMaxSize().padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        item {
            Text("Offline & sync", fontSize = 22.sp, fontWeight = FontWeight.Bold)
            Text(
                "Only sale creation is queued offline because the server requires and enforces a stable operation ID. Payments, voids, shipment transitions and delivery status changes stay online-only.",
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                fontSize = 12.sp
            )
        }
        item {
            Card {
                Column(Modifier.fillMaxWidth().padding(14.dp), verticalArrangement = Arrangement.spacedBy(7.dp)) {
                    Text("Sync status", fontWeight = FontWeight.Bold)
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        Text("Pending sales")
                        Text(pending.toString(), fontWeight = FontWeight.Bold)
                    }
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        Text("Needs attention")
                        Text(conflicts.toString(), color = if (conflicts > 0) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurface)
                    }
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        Text("Change cursor")
                        Text(cursor.toString())
                    }
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        Text("Cached change events")
                        Text(changes.toString())
                    }
                    Text(
                        if (lastSync > 0) "Last refresh: " + DateFormat.getDateTimeInstance().format(Date(lastSync))
                        else "No successful business snapshot has been cached yet.",
                        fontSize = 10.sp,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                    Text(status, fontSize = 11.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    Button(
                        onClick = {
                            runTask(null) {
                                val result = withContext(Dispatchers.IO) { NativeOfflineSync.run(context, api) }
                                status = result.message
                                reload()
                                if (result.retryable) throw java.io.IOException(result.message)
                            }
                        },
                        modifier = Modifier.fillMaxWidth(),
                        enabled = api.writesAllowed() || pending == 0
                    ) { Text("Sync now") }
                }
            }
        }
        if (queue.isNotEmpty()) {
            item { Text("Queued sale operations", fontWeight = FontWeight.Bold) }
            items(queue) { entry ->
                Card {
                    Column(Modifier.fillMaxWidth().padding(12.dp), verticalArrangement = Arrangement.spacedBy(5.dp)) {
                        Text("Operation " + entry.optString("operation_id"), fontWeight = FontWeight.SemiBold, fontSize = 11.sp)
                        val state = entry.optString("status")
                        Text(
                            when (state) {
                                "conflict" -> "Needs attention"
                                "account_mismatch" -> "Saved by another staff account"
                                else -> "Waiting to sync"
                            },
                            color = if (state != "pending") MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.primary,
                            fontSize = 10.sp
                        )
                        if (state == "account_mismatch") {
                            Text("Sign in as the original staff account to sync this sale, or discard it from this device.", fontSize = 10.sp)
                        }
                        if (entry.optString("error").isNotBlank() && entry.optString("error") != "null") {
                            Text(entry.optString("error"), fontSize = 11.sp, color = MaterialTheme.colorScheme.error)
                        }
                        if (state == "conflict" || state == "account_mismatch") {
                            TextButton(onClick = { discardOperationId = entry.optString("operation_id") }) {
                                Text("Discard saved sale", color = MaterialTheme.colorScheme.error)
                            }
                        }
                    }
                }
            }
        }
        item {
            TextButton(onClick = {
                NativeOfflineSyncScheduler.enqueue(context)
                status = "Automatic sync scheduled for the next available connection."
            }) { Text("Schedule automatic sync") }
        }
    }
    if (discardOperationId != null) {
        AlertDialog(
            onDismissRequest = { discardOperationId = null },
            title = { Text("Discard saved sale?") },
            text = { Text("This removes the encrypted offline sale from this device. It cannot be recovered from the server.") },
            confirmButton = {
                TextButton(onClick = {
                    val rows = NativeOfflineStore.queue(context)
                    val remaining = JSONArray()
                    for (index in 0 until rows.length()) {
                        val row = rows.optJSONObject(index) ?: continue
                        if (row.optString("operation_id") != discardOperationId) remaining.put(row)
                    }
                    NativeOfflineStore.saveQueue(context, remaining)
                    discardOperationId = null
                    reload()
                }) { Text("Discard", color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { discardOperationId = null }) { Text("Cancel") } }
        )
    }

}
