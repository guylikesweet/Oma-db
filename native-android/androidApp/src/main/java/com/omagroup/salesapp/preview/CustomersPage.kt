package com.omagroup.salesapp.preview

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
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
import org.json.JSONObject

private data class CustomerSummary(val key: String, val name: String, val phone: String, val address: String, val orders: List<JSONObject>)

@Composable
internal fun CustomersPage(api: OmaApi, runTask: (String?, suspend () -> Unit) -> Unit) {
    var sales by remember { mutableStateOf(JSONArray()) }
    var query by remember { mutableStateOf("") }
    var selected by remember { mutableStateOf<CustomerSummary?>(null) }
    LaunchedEffect(Unit) { runTask(null) { sales = withContext(Dispatchers.IO) { api.allSales() } } }
    val grouped = (0 until sales.length()).mapNotNull { sales.optJSONObject(it) }
        .filter { it.optString("customer_name").isNotBlank() }
        .groupBy { row -> row.optString("customer_phone").filter { it.isDigit() }.ifBlank { row.optString("customer_name").trim().lowercase() } }
        .map { (key, rows) ->
            val latest = rows.first()
            CustomerSummary(key, latest.optString("customer_name"), latest.optString("customer_phone"),
                listOf(latest.optString("customer_address"), latest.optString("customer_city"), latest.optString("customer_state")).filter { it.isNotBlank() }.joinToString(", "), rows)
        }.sortedBy { it.name.lowercase() }
    val filtered = grouped.filter { it.name.contains(query, true) || it.phone.contains(query, true) || it.address.contains(query, true) }
    Column(Modifier.fillMaxSize().padding(12.dp), verticalArrangement = Arrangement.spacedBy(9.dp)) {
        Text("Customer directory", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
        Text("Customers are consolidated by normalized phone number where available. Order records remain the source of truth.", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        OutlinedTextField(query, { query = it }, modifier = Modifier.fillMaxWidth(), label = { Text("Search name, phone or address") }, singleLine = true)
        Text("${filtered.size} customers · ${filtered.sumOf { it.orders.size }} orders", fontWeight = FontWeight.SemiBold)
        LazyColumn(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            items(filtered, key = { it.key }) { customer ->
                Card(onClick = { selected = customer }, modifier = Modifier.fillMaxWidth(), shape = RoundedCornerShape(16.dp), colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)) {
                    Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Row(horizontalArrangement = Arrangement.SpaceBetween, modifier = Modifier.fillMaxWidth()) {
                            Text(customer.name, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                            Text("${customer.orders.size} orders", color = MaterialTheme.colorScheme.primary)
                        }
                        Text(customer.phone.ifBlank { "No phone recorded" }, style = MaterialTheme.typography.bodySmall)
                        if (customer.address.isNotBlank()) Text(customer.address, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        Text("Latest order: ${customer.orders.first().optString("order_id").ifBlank { "—" }}", style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            }
        }
    }
    selected?.let { customer ->
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { selected = null },
            title = { Text(customer.name) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(customer.phone.ifBlank { "No phone recorded" })
                    if (customer.address.isNotBlank()) Text(customer.address)
                    Text("Order history", fontWeight = FontWeight.Bold)
                    customer.orders.forEach { order ->
                        Text("${order.optString("order_id")} · ${order.optString("sale_date")} · ₦${String.format(java.util.Locale.US, "%,.2f", order.optDouble("subtotal_amount"))}")
                        Text("${order.optString("payment_status")} · ${order.optString("order_status")}", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            },
            confirmButton = { androidx.compose.material3.TextButton(onClick = { selected = null }) { Text("Close") } }
        )
    }
}
