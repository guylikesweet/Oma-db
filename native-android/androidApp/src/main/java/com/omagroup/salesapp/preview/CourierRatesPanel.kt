package com.omagroup.salesapp.preview

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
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
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import java.util.UUID

@Composable
internal fun CourierRatesPanel(api: OmaApi, isAdmin: Boolean, runTask: (String?, suspend () -> Unit) -> Unit) {
    var rates by remember { mutableStateOf(JSONArray()) }
    var state by remember { mutableStateOf("") }
    var amount by remember { mutableStateOf("") }
    var editingId by remember { mutableStateOf<Int?>(null) }
    suspend fun refresh() { rates = withContext(Dispatchers.IO) { api.courierRates() } }
    LaunchedEffect(Unit) { runTask(null) { refresh() } }
    Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)) {
        Column(Modifier.fillMaxWidth().padding(15.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("Courier rates by state", fontWeight = FontWeight.Bold)
            Text("These rates are separate from inbound monthly sea and air freight rates.", color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodySmall)
            for (index in 0 until rates.length()) {
                val rate = rates.optJSONObject(index) ?: continue
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                    Column(Modifier.weight(1f)) {
                        Text(rate.optString("state"), fontWeight = FontWeight.SemiBold)
                        Text("₦${rate.optString("rate_per_cbm")} per CBM", color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodySmall)
                    }
                    if (isAdmin) {
                        TextButton(onClick = { editingId = rate.optInt("id"); state = rate.optString("state"); amount = rate.optString("rate_per_cbm") }) { Text("Edit") }
                        TextButton(onClick = { runTask("Courier rate deleted") { withContext(Dispatchers.IO) { api.deleteCourierRate(rate.optInt("id"), UUID.randomUUID().toString()) }; refresh() } }) { Text("Delete", color = MaterialTheme.colorScheme.error) }
                    }
                }
            }
            if (isAdmin) {
                OutlinedTextField(state, { state = it }, modifier = Modifier.fillMaxWidth(), label = { Text("State") }, singleLine = true)
                OutlinedTextField(amount, { amount = it.filter { ch -> ch.isDigit() || ch == '.' } }, modifier = Modifier.fillMaxWidth(), label = { Text("Courier rate (₦ per CBM)") }, singleLine = true)
                Button(onClick = { runTask(if (editingId == null) "Courier rate created" else "Courier rate updated") {
                    val id = editingId
                    withContext(Dispatchers.IO) { if (id == null) api.createCourierRate(state.trim(), amount, UUID.randomUUID().toString()) else api.updateCourierRate(id, state.trim(), amount, UUID.randomUUID().toString()) }
                    editingId = null; state = ""; amount = ""; refresh()
                } }, enabled = api.writesAllowed() && state.isNotBlank() && (amount.toBigDecimalOrNull()?.let { it >= java.math.BigDecimal.ZERO } == true), modifier = Modifier.fillMaxWidth()) { Text(if (editingId == null) "Add courier rate" else "Save courier rate") }
                if (editingId != null) TextButton(onClick = { editingId = null; state = ""; amount = "" }) { Text("Cancel edit") }
            } else Text("Courier rate changes are restricted to administrators.", color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodySmall)
        }
    }
}
