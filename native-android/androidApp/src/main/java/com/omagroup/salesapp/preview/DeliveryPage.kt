package com.omagroup.salesapp.preview

import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Environment
import android.provider.MediaStore
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.Checkbox
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.util.Locale
import java.util.UUID

@Composable
internal fun DeliveryPage(
    api: OmaApi,
    user: JSONObject,
    runTask: (String?, suspend () -> Unit) -> Unit
) {
    val context = LocalContext.current
    var readySales by remember { mutableStateOf(JSONArray()) }
    var suggestions by remember { mutableStateOf(JSONArray()) }
    var deliveries by remember { mutableStateOf(JSONArray()) }
    var selectedDelivery by remember { mutableStateOf<JSONObject?>(null) }
    val selectedSaleIds = remember { mutableStateListOf<Int>() }
    val operationIds = remember { mutableStateMapOf<String, String>() }
    var method by remember { mutableStateOf("Courier") }
    var address by remember { mutableStateOf("") }
    var notes by remember { mutableStateOf("") }
    var courierName by remember { mutableStateOf("") }
    var courierPhone by remember { mutableStateOf("") }
    var createOperationId by remember { mutableStateOf<String?>(null) }
    var statusCourierName by remember { mutableStateOf("") }
    var statusCourierPhone by remember { mutableStateOf("") }
    var recipientName by remember { mutableStateOf("") }
    var proofReference by remember { mutableStateOf("") }
    var failureReason by remember { mutableStateOf("") }
    var historyNote by remember { mutableStateOf("") }
    var packageWeight by remember { mutableStateOf("") }
    var packageDimensions by remember { mutableStateOf("") }
    var labelRemarks by remember { mutableStateOf("") }

    suspend fun refresh() {
        try {
            readySales = withContext(Dispatchers.IO) { api.readyDeliveries() }
            suggestions = withContext(Dispatchers.IO) { api.deliverySuggestions() }
            deliveries = withContext(Dispatchers.IO) { api.deliveries() }
        } catch (_: Exception) {
            val cached = NativeOfflineStore.snapshot(context, user.optInt("id"))
            readySales = cached.optJSONArray("ready_deliveries") ?: JSONArray()
            suggestions = cached.optJSONArray("delivery_suggestions") ?: JSONArray()
            deliveries = cached.optJSONArray("deliveries") ?: JSONArray()
        }
    }

    LaunchedEffect(Unit) { runTask(null) { refresh() } }

    fun saleById(id: Int): JSONObject? {
        for (index in 0 until readySales.length()) {
            val sale = readySales.optJSONObject(index) ?: continue
            if (sale.optInt("id") == id) return sale
        }
        return null
    }

    fun normalizeText(value: String): String =
        value.trim().lowercase().split(Regex("\\s+")).joinToString(" ")

    fun normalizePhone(value: String): String {
        val digits = value.filter { it.isDigit() }
        return if (digits.length >= 10) digits.takeLast(10) else digits
    }

    val selectedSales = selectedSaleIds.mapNotNull { saleById(it) }
    val batchIds = selectedSales.map { it.optInt("batch_id") }.toSet()
    val sameBatch = selectedSales.size < 2 || (batchIds.size == 1 && batchIds.first() > 0)
    val sameCustomerAttribute = selectedSales.size < 2 || listOf(
        selectedSales.map { normalizePhone(it.optString("customer_phone")) },
        selectedSales.map { normalizeText(it.optString("customer_name")) },
        selectedSales.map { normalizeText(it.optString("customer_city")) },
        selectedSales.map { normalizeText(it.optString("customer_state")) }
    ).any { values ->
        values.firstOrNull().orEmpty().isNotBlank() && values.distinct().size == 1
    }
    val canCreate = api.writesAllowed() && selectedSales.isNotEmpty() &&
        (selectedSales.size == 1 || (sameBatch && sameCustomerAttribute)) &&
        method.isNotBlank() && (selectedSales.size == 1 || address.isNotBlank())

    Column(
        modifier = Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Text("Fulfilment & delivery", fontSize = 22.sp, fontWeight = FontWeight.Bold)
        Text(
            "Only sales whose shipping is settled (or stock sales) can be assigned. Consolidation is optional and restricted to one shipment batch.",
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            fontSize = 11.sp
        )
        if (!api.writesAllowed()) {
            Text("READ-ONLY PREVIEW · Delivery changes are disabled against production.", color = MaterialTheme.colorScheme.error, fontSize = 11.sp)
        }

        Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)) {
            Column(Modifier.fillMaxWidth().padding(14.dp), verticalArrangement = Arrangement.spacedBy(7.dp)) {
                Text("Ready for delivery", fontWeight = FontWeight.Bold, fontSize = 15.sp)
                if (readySales.length() == 0) Text("No sales are ready for delivery.", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 11.sp)
                for (index in 0 until readySales.length()) {
                    val sale = readySales.optJSONObject(index) ?: continue
                    val id = sale.optInt("id")
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Checkbox(
                            checked = id in selectedSaleIds,
                            onCheckedChange = { checked ->
                                if (checked && id !in selectedSaleIds) selectedSaleIds.add(id)
                                if (!checked) selectedSaleIds.remove(id)
                            },
                            enabled = api.writesAllowed()
                        )
                        Column(Modifier.weight(1f)) {
                            Text("${sale.optString("order_id")} · ${sale.optString("customer_name")}", fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
                            Text(
                                "Phone: ${sale.optString("customer_phone")} · Batch: ${sale.optInt("batch_id").takeIf { it > 0 } ?: "Stock / none"}",
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                fontSize = 10.sp
                            )
                        }
                    }
                }
                if (selectedSales.size > 1 && !sameBatch) {
                    Text("These sales belong to different shipment batches. Select sales from one batch only.", color = MaterialTheme.colorScheme.error, fontSize = 11.sp)
                } else if (selectedSales.size > 1 && !sameCustomerAttribute) {
                    Text("Selected sales do not share a normalized phone, customer name, city or state. Create separate deliveries.", color = MaterialTheme.colorScheme.error, fontSize = 11.sp)
                }
            }
        }

        if (suggestions.length() > 0) {
            Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)) {
                Column(Modifier.fillMaxWidth().padding(14.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text("Consolidation suggestions", fontWeight = FontWeight.Bold, fontSize = 15.sp)
                    for (index in 0 until suggestions.length()) {
                        val group = suggestions.optJSONObject(index) ?: continue
                        val ids = group.optJSONArray("sale_ids") ?: JSONArray()
                        val groupIds = (0 until ids.length()).map { ids.optInt(it) }
                        val groupSales = groupIds.mapNotNull { saleById(it) }
                        val groupBatchIds = groupSales.map { it.optInt("batch_id") }.toSet()
                        if (groupSales.size != groupIds.size || groupBatchIds.size != 1 || groupBatchIds.first() <= 0) continue
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Column(Modifier.weight(1f)) {
                                Text(group.optString("label"), fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
                                Text("${group.optString("value")} · ${groupIds.size} sales · same batch", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 10.sp)
                            }
                            TextButton(onClick = {
                                selectedSaleIds.clear()
                                selectedSaleIds.addAll(groupIds)
                            }, enabled = api.writesAllowed()) { Text("Select") }
                        }
                    }
                }
            }
        }

        Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)) {
            Column(Modifier.fillMaxWidth().padding(14.dp), verticalArrangement = Arrangement.spacedBy(7.dp)) {
                Text("Create delivery", fontWeight = FontWeight.Bold, fontSize = 15.sp)
                Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    listOf("Courier", "Self Pickup", "Interstate").forEach { value ->
                        TextButton(onClick = { method = value }, enabled = api.writesAllowed()) {
                            Text(if (method == value) "✓ $value" else value, fontSize = 10.sp)
                        }
                    }
                }
                OutlinedTextField(value = address, onValueChange = { address = it }, label = { Text("Delivery address") }, modifier = Modifier.fillMaxWidth(), minLines = 2, enabled = api.writesAllowed())
                OutlinedTextField(value = courierName, onValueChange = { courierName = it }, label = { Text("Courier name (optional)") }, modifier = Modifier.fillMaxWidth(), singleLine = true, enabled = api.writesAllowed())
                OutlinedTextField(value = courierPhone, onValueChange = { courierPhone = it }, label = { Text("Courier phone (optional)") }, modifier = Modifier.fillMaxWidth(), singleLine = true, enabled = api.writesAllowed())
                OutlinedTextField(value = notes, onValueChange = { notes = it }, label = { Text("Delivery notes (optional)") }, modifier = Modifier.fillMaxWidth(), minLines = 2, enabled = api.writesAllowed())
                Button(
                    onClick = {
                        val op = createOperationId ?: UUID.randomUUID().toString().also { createOperationId = it }
                        runTask("Delivery created") {
                            try {
                                withContext(Dispatchers.IO) {
                                    api.createDelivery(selectedSaleIds.toList(), method, address, notes, courierName, courierPhone, op)
                                }
                                createOperationId = null
                                selectedSaleIds.clear()
                                address = ""
                                notes = ""
                                courierName = ""
                                courierPhone = ""
                                refresh()
                            } catch (error: ApiException) {
                                if (error.statusCode in 400..499) createOperationId = null
                                throw error
                            }
                        }
                    },
                    enabled = canCreate,
                    modifier = Modifier.fillMaxWidth()
                ) { Text("Create delivery record") }
            }
        }

        Text("Delivery tracking", fontWeight = FontWeight.Bold, fontSize = 16.sp)
        if (deliveries.length() == 0) Text("No delivery records yet.", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 11.sp)
        for (index in 0 until deliveries.length()) {
            val delivery = deliveries.optJSONObject(index) ?: continue
            val id = delivery.optInt("id")
            Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)) {
                Column(Modifier.fillMaxWidth().padding(12.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text("Delivery #$id · ${delivery.optString("status")}", fontWeight = FontWeight.Bold, fontSize = 13.sp)
                    Text("${delivery.optString("method")} · ${delivery.optString("courier_name")}", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 11.sp)
                    Text("Orders: ${(delivery.optJSONArray("sale_ids") ?: JSONArray()).length()}", fontSize = 10.sp)
                    TextButton(onClick = {
                        selectedDelivery = delivery
                        statusCourierName = delivery.optString("courier_name")
                        statusCourierPhone = delivery.optString("courier_phone")
                        recipientName = delivery.optString("recipient_name")
                        proofReference = delivery.optString("proof_reference")
                        failureReason = delivery.optString("failure_reason")
                        historyNote = ""
                        packageWeight = delivery.optString("package_weight_kg")
                        packageDimensions = delivery.optString("package_dimensions")
                        labelRemarks = delivery.optString("remarks")
                    }) { Text("Manage delivery") }
                }
            }
        }

        selectedDelivery?.let { delivery ->
            val deliveryId = delivery.optInt("id")
            val currentStatus = delivery.optString("status")
            Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)) {
                Column(Modifier.fillMaxWidth().padding(14.dp), verticalArrangement = Arrangement.spacedBy(7.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) {
                            Text("Delivery #$deliveryId", fontWeight = FontWeight.Bold, fontSize = 16.sp)
                            Text(currentStatus, color = MaterialTheme.colorScheme.primary, fontSize = 12.sp)
                        }
                        TextButton(onClick = { selectedDelivery = null }) { Text("Close") }
                    }
                    Text("Status history", fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
                    val events = delivery.optJSONArray("status_history") ?: JSONArray()
                    for (index in 0 until events.length()) {
                        val event = events.optJSONObject(index) ?: continue
                        Text(
                            "${event.optString("from_status").ifBlank { "Created" }} → ${event.optString("to_status")}",
                            fontWeight = FontWeight.SemiBold,
                            fontSize = 11.sp
                        )
                        Text("${event.optString("note")} · ${event.optString("changed_by")} · ${event.optString("changed_at")}", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 10.sp)
                    }

                    Text("Update status", fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
                    OutlinedTextField(value = statusCourierName, onValueChange = { statusCourierName = it }, label = { Text("Courier name") }, modifier = Modifier.fillMaxWidth(), singleLine = true, enabled = api.writesAllowed())
                    OutlinedTextField(value = statusCourierPhone, onValueChange = { statusCourierPhone = it }, label = { Text("Courier phone") }, modifier = Modifier.fillMaxWidth(), singleLine = true, enabled = api.writesAllowed())
                    OutlinedTextField(value = recipientName, onValueChange = { recipientName = it }, label = { Text("Recipient name (for delivered)") }, modifier = Modifier.fillMaxWidth(), singleLine = true, enabled = api.writesAllowed())
                    OutlinedTextField(value = proofReference, onValueChange = { proofReference = it }, label = { Text("Proof / tracking reference") }, modifier = Modifier.fillMaxWidth(), singleLine = true, enabled = api.writesAllowed())
                    OutlinedTextField(value = failureReason, onValueChange = { failureReason = it }, label = { Text("Return / failure reason") }, modifier = Modifier.fillMaxWidth(), minLines = 2, enabled = api.writesAllowed())
                    OutlinedTextField(value = historyNote, onValueChange = { historyNote = it }, label = { Text("History note (optional)") }, modifier = Modifier.fillMaxWidth(), minLines = 2, enabled = api.writesAllowed())

                    listOf("Pending", "Out for Delivery", "Delivered", "Returned").forEach { nextStatus ->
                        val requiredFieldsValid = when (nextStatus) {
                            "Out for Delivery" -> statusCourierName.isNotBlank() && statusCourierPhone.isNotBlank()
                            "Delivered" -> recipientName.isNotBlank() && proofReference.isNotBlank()
                            "Returned" -> failureReason.isNotBlank()
                            else -> true
                        }
                        OutlinedButton(
                            onClick = {
                                val key = "delivery-$deliveryId-$nextStatus"
                                val op = operationIds[key] ?: UUID.randomUUID().toString().also { operationIds[key] = it }
                                runTask("Delivery status updated") {
                                    try {
                                        val updated = withContext(Dispatchers.IO) {
                                            api.updateDeliveryStatus(
                                                deliveryId, nextStatus, op, statusCourierName, statusCourierPhone,
                                                recipientName, proofReference, failureReason, historyNote
                                            )
                                        }
                                        operationIds.remove(key)
                                        refresh()
                                        selectedDelivery = updated
                                    } catch (error: ApiException) {
                                        if (error.statusCode in 400..499) operationIds.remove(key)
                                        throw error
                                    }
                                }
                            },
                            enabled = api.writesAllowed() && requiredFieldsValid && nextStatus != currentStatus,
                            modifier = Modifier.fillMaxWidth()
                        ) { Text("Set status: $nextStatus") }
                    }

                    Text("Delivery label", fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
                    OutlinedTextField(value = packageWeight, onValueChange = { packageWeight = it.filter { ch -> ch.isDigit() || ch == '.' } }, label = { Text("Package weight (kg)") }, modifier = Modifier.fillMaxWidth(), singleLine = true, enabled = api.writesAllowed())
                    OutlinedTextField(value = packageDimensions, onValueChange = { packageDimensions = it }, label = { Text("Package dimensions (L × W × H)") }, modifier = Modifier.fillMaxWidth(), singleLine = true, enabled = api.writesAllowed())
                    OutlinedTextField(value = labelRemarks, onValueChange = { labelRemarks = it }, label = { Text("Label remarks (optional)") }, modifier = Modifier.fillMaxWidth(), minLines = 2, enabled = api.writesAllowed())
                    Button(
                        onClick = {
                            val key = "label-$deliveryId"
                            val op = operationIds[key] ?: UUID.randomUUID().toString().also { operationIds[key] = it }
                            runTask("Server-generated delivery label saved to Downloads/OmaSales") {
                                try {
                                    withContext(Dispatchers.IO) {
                                        api.prepareDeliveryLabel(deliveryId, packageWeight, packageDimensions, labelRemarks, op)
                                    }
                                    operationIds.remove(key)
                                    val bytes = withContext(Dispatchers.IO) { api.deliveryLabelPdf(deliveryId) }
                                    val uri = withContext(Dispatchers.IO) { saveDeliveryLabel(context, "delivery-label-$deliveryId.pdf", bytes) }
                                    openDeliveryLabel(context, uri)
                                    refresh()
                                    selectedDelivery = withContext(Dispatchers.IO) {
                                        api.deliveries().let { list ->
                                            (0 until list.length()).mapNotNull { list.optJSONObject(it) }.firstOrNull { it.optInt("id") == deliveryId }
                                        }
                                    }
                                } catch (error: ApiException) {
                                    if (error.statusCode in 400..499) operationIds.remove(key)
                                    throw error
                                }
                            }
                        },
                        enabled = api.writesAllowed() && packageWeight.toDoubleOrNull()?.let { it > 0 } == true && packageDimensions.isNotBlank(),
                        modifier = Modifier.fillMaxWidth()
                    ) { Text("Prepare and open server label PDF") }
                }
            }
        }
    }
}

private fun saveDeliveryLabel(context: Context, filename: String, bytes: ByteArray): Uri {
    val values = ContentValues().apply {
        put(MediaStore.MediaColumns.DISPLAY_NAME, filename)
        put(MediaStore.MediaColumns.MIME_TYPE, "application/pdf")
        put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS + "/OmaSales")
        put(MediaStore.MediaColumns.IS_PENDING, 1)
    }
    val uri = context.contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
        ?: error("Could not create the delivery label file.")
    try {
        context.contentResolver.openOutputStream(uri)?.use { it.write(bytes) }
            ?: error("Could not write the delivery label file.")
        context.contentResolver.update(uri, ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }, null, null)
        return uri
    } catch (error: Exception) {
        context.contentResolver.delete(uri, null, null)
        throw error
    }
}

private fun openDeliveryLabel(context: Context, uri: Uri) {
    val intent = Intent(Intent.ACTION_VIEW).apply {
        setDataAndType(uri, "application/pdf")
        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }
    context.startActivity(Intent.createChooser(intent, "Open delivery label"))
}
