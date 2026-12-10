package com.omagroup.salesapp.preview

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.widget.Toast
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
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
import java.math.BigDecimal
import java.util.Locale
import java.util.UUID

@Composable
internal fun ShippingPage(
    api: OmaApi,
    user: JSONObject,
    runTask: (String?, suspend () -> Unit) -> Unit,
    initialBatchID: Int? = null
) {
    val context = LocalContext.current
    val isAdmin = user.optBoolean("is_admin")
    var sales by remember { mutableStateOf(JSONArray()) }
    var batches by remember { mutableStateOf(JSONArray()) }
    var seaRates by remember { mutableStateOf(JSONArray()) }
    var airRates by remember { mutableStateOf(JSONArray()) }
    var selectedBatch by remember { mutableStateOf<JSONObject?>(null) }
    var reminders by remember { mutableStateOf(JSONArray()) }
    var arrivalNotices by remember { mutableStateOf(JSONArray()) }
    var batchName by remember { mutableStateOf("") }
    var batchNotes by remember { mutableStateOf("") }
    var transportMode by remember { mutableStateOf("sea") }
    var seaRateInput by remember { mutableStateOf("") }
    var normalAirRateInput by remember { mutableStateOf("") }
    var expressAirRateInput by remember { mutableStateOf("") }
    var pendingCreateOperationId by remember { mutableStateOf<String?>(null) }
    val selectedSaleIds = remember { mutableStateListOf<Int>() }
    val discountPercentages = remember { mutableStateMapOf<String, String>() }
    val settlementConfirmations = remember { mutableStateMapOf<Int, Boolean>() }
    val operationIds = remember { mutableStateMapOf<String, String>() }

    suspend fun refreshData() {
        try {
            sales = withContext(Dispatchers.IO) { api.sales(500, 0) }
            batches = withContext(Dispatchers.IO) { api.batches() }
            seaRates = withContext(Dispatchers.IO) { api.monthlyShippingRates() }
            airRates = withContext(Dispatchers.IO) { api.monthlyAirRates() }
        } catch (_: Exception) {
            val cached = NativeOfflineStore.snapshot(context, user.optInt("id"))
            sales = cached.optJSONArray("sales") ?: JSONArray()
            batches = cached.optJSONArray("batches") ?: JSONArray()
            seaRates = cached.optJSONArray("sea_rates") ?: JSONArray()
            airRates = cached.optJSONArray("air_rates") ?: JSONArray()
        }
        seaRates.optJSONObject(0)?.let { seaRateInput = it.optString("rate_per_cbm") }
        normalAirRateInput = latestAirRate(airRates, "normal")?.optString("rate_per_kg").orEmpty()
        expressAirRateInput = latestAirRate(airRates, "express")?.optString("rate_per_kg").orEmpty()
    }

    LaunchedEffect(Unit) {
        runTask(null) { refreshData() }
    }

    LaunchedEffect(initialBatchID, batches.length()) {
        val targetID = initialBatchID ?: return@LaunchedEffect
        val match = (0 until batches.length()).mapNotNull { batches.optJSONObject(it) }
            .firstOrNull { it.optInt("id") == targetID }
        if (match != null) {
            runTask(null) {
                selectedBatch = withContext(Dispatchers.IO) { api.batchDetail(targetID) }
                reminders = JSONArray()
                arrivalNotices = JSONArray()
            }
        }
    }

    fun saleById(id: Int): JSONObject? {
        for (index in 0 until sales.length()) {
            val sale = sales.optJSONObject(index) ?: continue
            if (sale.optInt("id") == id) return sale
        }
        return null
    }

    val availableSales = (0 until sales.length()).mapNotNull { sales.optJSONObject(it) }
        .filter { sale ->
            sale.optString("sale_type", "preorder") != "stock" &&
                sale.optString("order_status") != "Cancelled" &&
                sale.optInt("batch_id") == 0 &&
                sale.optInt("delivery_id") == 0 &&
                !sale.optBoolean("shipping_payment_settled")
        }

    val selectedDiscountItemIds = selectedSaleIds.flatMap { saleId ->
        val sale = saleById(saleId) ?: return@flatMap emptyList()
        val items = sale.optJSONArray("items") ?: JSONArray()
        (0 until items.length()).mapNotNull { index ->
            val item = items.optJSONObject(index) ?: return@mapNotNull null
            if (item.optBoolean("shared_space_eligible")) item.optInt("id").toString() else null
        }
    }
    val discountsValid = selectedDiscountItemIds.all { itemId ->
        val value = discountPercentages[itemId]?.toBigDecimalOrNull()
        value != null && value >= BigDecimal.ZERO && value <= BigDecimal("100")
    }
    val canCreateBatch = api.writesAllowed() && batchName.isNotBlank() &&
        selectedSaleIds.isNotEmpty() && discountsValid

    Column(
        modifier = Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp)
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text("Shipping operations", fontSize = 23.sp, fontWeight = FontWeight.Bold)
            Text(
                "Create locked shipment manifests, manage monthly freight rates and record arrival.",
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                fontSize = 12.sp
            )
        }
        if (!api.writesAllowed()) {
            Text(
                "READ-ONLY PREVIEW · Shipment and rate changes are disabled while connected to production.",
                color = MaterialTheme.colorScheme.error,
                fontSize = 11.sp
            )
        }

        Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)) {
            Column(Modifier.fillMaxWidth().padding(15.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("Monthly freight rates", fontWeight = FontWeight.Bold, fontSize = 16.sp)
                Text(
                    "The server applies the rate for the batch's arrival month and calculates final shipping cost. Packing is charged separately by actual weight (₦1,115/kg fallback).",
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    fontSize = 11.sp
                )
                Text("Sea: ${latestSeaRateLabel(seaRates)}", fontWeight = FontWeight.SemiBold)
                Text("Normal & Sensitive Air: ${latestAirRateLabel(airRates, "normal")}")
                Text("Express Air: ${latestAirRateLabel(airRates, "express")}")
                if (isAdmin) {
                    OutlinedTextField(
                        value = seaRateInput,
                        onValueChange = { seaRateInput = it.filter { ch -> ch.isDigit() || ch == '.' } },
                        label = { Text("Current-month sea rate (₦ per CBM)") },
                        modifier = Modifier.fillMaxWidth(),
                        singleLine = true,
                        enabled = api.writesAllowed()
                    )
                    Button(
                        onClick = {
                            val op = operationIds["sea-rate"] ?: UUID.randomUUID().toString().also { operationIds["sea-rate"] = it }
                            runTask("Current-month sea rate saved") {
                                try {
                                    withContext(Dispatchers.IO) { api.createMonthlyShippingRate(seaRateInput, op) }
                                    operationIds.remove("sea-rate")
                                    refreshData()
                                } catch (error: ApiException) {
                                    if (error.statusCode in 400..499) operationIds.remove("sea-rate")
                                    throw error
                                }
                            }
                        },
                        enabled = api.writesAllowed() && seaRateInput.toBigDecimalOrNull()?.let { it >= BigDecimal.ZERO } == true,
                        modifier = Modifier.fillMaxWidth()
                    ) { Text("Save sea rate") }

                    OutlinedTextField(
                        value = normalAirRateInput,
                        onValueChange = { normalAirRateInput = it.filter { ch -> ch.isDigit() || ch == '.' } },
                        label = { Text("Normal & Sensitive Air rate (₦ per volumetric kg)") },
                        modifier = Modifier.fillMaxWidth(),
                        singleLine = true,
                        enabled = api.writesAllowed()
                    )
                    Button(
                        onClick = {
                            val op = operationIds["normal-air-rate"] ?: UUID.randomUUID().toString().also { operationIds["normal-air-rate"] = it }
                            runTask("Normal & Sensitive Air rate saved") {
                                try {
                                    withContext(Dispatchers.IO) { api.createMonthlyAirRate("normal", normalAirRateInput, op) }
                                    operationIds.remove("normal-air-rate")
                                    refreshData()
                                } catch (error: ApiException) {
                                    if (error.statusCode in 400..499) operationIds.remove("normal-air-rate")
                                    throw error
                                }
                            }
                        },
                        enabled = api.writesAllowed() && normalAirRateInput.toBigDecimalOrNull()?.let { it >= BigDecimal.ZERO } == true,
                        modifier = Modifier.fillMaxWidth()
                    ) { Text("Save Normal & Sensitive Air rate") }

                    OutlinedTextField(
                        value = expressAirRateInput,
                        onValueChange = { expressAirRateInput = it.filter { ch -> ch.isDigit() || ch == '.' } },
                        label = { Text("Express Air rate (₦ per volumetric kg)") },
                        modifier = Modifier.fillMaxWidth(),
                        singleLine = true,
                        enabled = api.writesAllowed()
                    )
                    Button(
                        onClick = {
                            val op = operationIds["express-air-rate"] ?: UUID.randomUUID().toString().also { operationIds["express-air-rate"] = it }
                            runTask("Express Air rate saved") {
                                try {
                                    withContext(Dispatchers.IO) { api.createMonthlyAirRate("express", expressAirRateInput, op) }
                                    operationIds.remove("express-air-rate")
                                    refreshData()
                                } catch (error: ApiException) {
                                    if (error.statusCode in 400..499) operationIds.remove("express-air-rate")
                                    throw error
                                }
                            }
                        },
                        enabled = api.writesAllowed() && expressAirRateInput.toBigDecimalOrNull()?.let { it >= BigDecimal.ZERO } == true,
                        modifier = Modifier.fillMaxWidth()
                    ) { Text("Save Express Air rate") }
                } else {
                    Text("Rate changes are restricted to administrators.", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 11.sp)
                }
                Text(
                    "Normal and Sensitive shipments share one air rate. Express Air has its own rate.",
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    fontSize = 10.sp
                )
            }
        }

        Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)) {
            Column(Modifier.fillMaxWidth().padding(15.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("Create shipment batch", fontWeight = FontWeight.Bold, fontSize = 16.sp)
                Text(
                    "Select every sale for this consignment now. The manifest becomes locked immediately after creation.",
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    fontSize = 11.sp
                )
                OutlinedTextField(
                    value = batchName,
                    onValueChange = { batchName = it },
                    label = { Text("Batch name *") },
                    modifier = Modifier.fillMaxWidth(),
                    singleLine = true,
                    enabled = api.writesAllowed()
                )
                OutlinedTextField(
                    value = batchNotes,
                    onValueChange = { batchNotes = it },
                    label = { Text("Notes (optional)") },
                    modifier = Modifier.fillMaxWidth(),
                    minLines = 2,
                    enabled = api.writesAllowed()
                )
                Text("Transport mode", fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
                Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    listOf("sea" to "Sea", "air" to "Normal & Sensitive Air", "air_express" to "Express Air").forEach { (key, label) ->
                        TextButton(onClick = { transportMode = key }, enabled = api.writesAllowed()) {
                            Text(if (transportMode == key) "✓ $label" else label, fontSize = 10.sp)
                        }
                    }
                }
                Text("Eligible preorder sales", fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
                if (availableSales.isEmpty()) {
                    Text("There are no unassigned preorder sales available for a new batch.", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 11.sp)
                }
                availableSales.forEach { sale ->
                    val saleId = sale.optInt("id")
                    val selected = saleId in selectedSaleIds
                    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Checkbox(
                                checked = selected,
                                onCheckedChange = { checked ->
                                    if (checked && saleId !in selectedSaleIds) selectedSaleIds.add(saleId)
                                    if (!checked) {
                                        selectedSaleIds.remove(saleId)
                                        val itemArray = sale.optJSONArray("items") ?: JSONArray()
                                        for (index in 0 until itemArray.length()) {
                                            val itemId = itemArray.optJSONObject(index)?.optInt("id")?.toString()
                                            if (itemId != null) discountPercentages.remove(itemId)
                                        }
                                    }
                                },
                                enabled = api.writesAllowed()
                            )
                            Column(Modifier.weight(1f)) {
                                Text("${sale.optString("order_id")} · ${sale.optString("customer_name")}", fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
                                Text("${sale.optString("payment_status")} · ${sale.optString("order_status")}", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 10.sp)
                            }
                            Text(shippingNaira(sale.optDouble("subtotal_amount")), fontWeight = FontWeight.SemiBold, fontSize = 11.sp)
                        }
                        if (selected) {
                            val items = sale.optJSONArray("items") ?: JSONArray()
                            for (index in 0 until items.length()) {
                                val item = items.optJSONObject(index) ?: continue
                                if (!item.optBoolean("shared_space_eligible")) continue
                                val itemKey = item.optInt("id").toString()
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    Text(
                                        "${item.optString("product_name", "Product")} · Qty ${item.optInt("qty")}",
                                        Modifier.weight(1f),
                                        fontSize = 11.sp
                                    )
                                    OutlinedTextField(
                                        value = discountPercentages[itemKey].orEmpty(),
                                        onValueChange = { discountPercentages[itemKey] = it.filter { ch -> ch.isDigit() || ch == '.' } },
                                        label = { Text("Discount %") },
                                        modifier = Modifier.width(112.dp),
                                        singleLine = true,
                                        enabled = api.writesAllowed()
                                    )
                                }
                            }
                        }
                    }
                }
                if (selectedDiscountItemIds.isNotEmpty()) {
                    Text(
                        "Enter a percentage for each eligible product line. The discount applies only to that line's volume-based freight, not packing.",
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        fontSize = 10.sp
                    )
                }
                Button(
                    onClick = {
                        val operationId = pendingCreateOperationId ?: UUID.randomUUID().toString().also { pendingCreateOperationId = it }
                        val discounts = JSONObject()
                        selectedSaleIds.forEach { id ->
                            val selectedSale = saleById(id) ?: return@forEach
                            val items = selectedSale.optJSONArray("items") ?: JSONArray()
                            for (index in 0 until items.length()) {
                                val item = items.optJSONObject(index) ?: continue
                                if (item.optBoolean("shared_space_eligible")) {
                                    val itemId = item.optInt("id").toString()
                                    discounts.put(itemId, discountPercentages[itemId])
                                }
                            }
                        }
                        runTask("Shipment batch created; manifest is now locked") {
                            try {
                                val created = withContext(Dispatchers.IO) {
                                    api.createBatch(batchName, transportMode, batchNotes, selectedSaleIds.toList(), discounts, operationId)
                                }
                                pendingCreateOperationId = null
                                selectedSaleIds.clear()
                                discountPercentages.clear()
                                batchName = ""
                                batchNotes = ""
                                refreshData()
                                selectedBatch = created
                                reminders = JSONArray()
                                arrivalNotices = JSONArray()
                            } catch (error: ApiException) {
                                if (error.statusCode in 400..499) pendingCreateOperationId = null
                                throw error
                            }
                        }
                    },
                    enabled = canCreateBatch,
                    modifier = Modifier.fillMaxWidth()
                ) { Text("Create locked shipment batch") }
                Text("A departed batch cannot accept later sales. Create a separate batch for any subsequent consignment.", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 10.sp)
            }
        }

        Text("Shipment batches", fontWeight = FontWeight.Bold, fontSize = 16.sp)
        if (batches.length() == 0) Text("No shipment batches have been created.", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 12.sp)
        for (index in 0 until batches.length()) {
            val batch = batches.optJSONObject(index) ?: continue
            val batchId = batch.optInt("id")
            val saleIds = batch.optJSONArray("sale_ids") ?: JSONArray()
            Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)) {
                Column(Modifier.fillMaxWidth().padding(13.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(batch.optString("name"), fontWeight = FontWeight.Bold)
                    Text(
                        "${batch.optString("status")} · ${shippingModeLabel(batch.optString("transport_mode"))} · ${saleIds.length()} sale(s)",
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        fontSize = 11.sp
                    )
                    TextButton(onClick = {
                        runTask(null) {
                            selectedBatch = withContext(Dispatchers.IO) { api.batchDetail(batchId) }
                            reminders = JSONArray()
                            arrivalNotices = JSONArray()
                        }
                    }) { Text("Open manifest") }
                }
            }
        }

        selectedBatch?.let { batch ->
            val batchId = batch.optInt("id")
            val status = batch.optString("status")
            val inTransit = status == "In Transit"
            val arrived = status == "Arrived - Awaiting Shipping Payment"
            val batchSales = (0 until sales.length()).mapNotNull { sales.optJSONObject(it) }
                .filter { it.optInt("batch_id") == batchId }

            Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)) {
                Column(Modifier.fillMaxWidth().padding(15.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) {
                            Text("Batch manifest", fontWeight = FontWeight.Bold, fontSize = 16.sp)
                            Text(batch.optString("name"), color = MaterialTheme.colorScheme.primary, fontWeight = FontWeight.SemiBold)
                        }
                        TextButton(onClick = { selectedBatch = null; reminders = JSONArray(); arrivalNotices = JSONArray() }) { Text("Close") }
                    }
                    Text("${status} · ${shippingModeLabel(batch.optString("transport_mode"))}", fontSize = 11.sp)
                    Text("Manifest contains ${batchSales.size} sale(s). Contents are locked; later sales cannot be added.", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 10.sp)
                    val batchMode = batch.optString("transport_mode")
                    val requiredAirRateType = if (batchMode == "air_express") "express" else "normal"
                    val hasArrivalRate = batchMode == "sea" || latestAirRate(airRates, requiredAirRateType) != null
                    if (inTransit && isAdmin && !hasArrivalRate) {
                        Text("No Air rate is configured for this batch mode. Add an Air rate before marking the batch arrived.", color = MaterialTheme.colorScheme.error, fontSize = 11.sp)
                    }
                    if (inTransit && isAdmin) {
                        Button(
                            onClick = {
                                val key = "arrive-$batchId"
                                val op = operationIds[key] ?: UUID.randomUUID().toString().also { operationIds[key] = it }
                                runTask("Batch marked arrived; actual freight recalculated using the arrival-month rates") {
                                    try {
                                        withContext(Dispatchers.IO) { api.arriveBatch(batchId, op) }
                                        operationIds.remove(key)
                                        refreshData()
                                        selectedBatch = withContext(Dispatchers.IO) { api.batchDetail(batchId) }
                                    } catch (error: ApiException) {
                                        if (error.statusCode in 400..499) operationIds.remove(key)
                                        throw error
                                    }
                                }
                            },
                            enabled = api.writesAllowed() && hasArrivalRate,
                            modifier = Modifier.fillMaxWidth()
                        ) { Text("Mark batch arrived") }
                    }
                    if (arrived && isAdmin) {
                        OutlinedButton(
                            onClick = {
                                val key = "undo-arrive-$batchId"
                                val op = operationIds[key] ?: UUID.randomUUID().toString().also { operationIds[key] = it }
                                runTask("Batch arrival reversed") {
                                    try {
                                        withContext(Dispatchers.IO) { api.undoBatchArrival(batchId, op) }
                                        operationIds.remove(key)
                                        refreshData()
                                        selectedBatch = withContext(Dispatchers.IO) { api.batchDetail(batchId) }
                                    } catch (error: ApiException) {
                                        if (error.statusCode in 400..499) operationIds.remove(key)
                                        throw error
                                    }
                                }
                            },
                            enabled = api.writesAllowed(),
                            modifier = Modifier.fillMaxWidth()
                        ) { Text("Undo arrival") }
                    }
                    if (inTransit) {
                        OutlinedButton(
                            onClick = {
                                runTask(null) { reminders = withContext(Dispatchers.IO) { api.batchPaymentReminders(batchId) } }
                            },
                            modifier = Modifier.fillMaxWidth()
                        ) { Text("Load 35-day payment reminders") }
                    }
                    if (arrived) {
                        OutlinedButton(
                            onClick = {
                                runTask(null) { arrivalNotices = withContext(Dispatchers.IO) { api.batchArrivalNotices(batchId) } }
                            },
                            modifier = Modifier.fillMaxWidth()
                        ) { Text("Load customer arrival notices") }
                    }

                    if (reminders.length() > 0) {
                        Text("Payment reminders", fontWeight = FontWeight.SemiBold)
                        for (index in 0 until reminders.length()) {
                            val notice = reminders.optJSONObject(index) ?: continue
                            val message = notice.optString("message")
                            Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceVariant)) {
                                Column(Modifier.fillMaxWidth().padding(10.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                    Text("${notice.optString("customer_name")} · ${notice.optString("phone")}", fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
                                    Text("Product outstanding: ${shippingNaira(notice.optDouble("product_outstanding"))}", fontSize = 11.sp)
                                    Text("Estimated shipping after discount: ${shippingNaira(notice.optDouble("estimated_shipping_after_discount"))}", fontSize = 11.sp)
                                    Text("Demurrage from day 6: ${shippingNaira(notice.optDouble("daily_demurrage"))} per day", color = MaterialTheme.colorScheme.error, fontSize = 10.sp)
                                    TextButton(onClick = { copyShippingText(context, message) }) { Text("Copy WhatsApp reminder") }
                                    TextButton(onClick = { openShippingUrl(context, notice.optString("whatsapp_url")) }) { Text("Open WhatsApp") }
                                }
                            }
                        }
                    }
                    if (arrivalNotices.length() > 0) {
                        Text("Arrival notices", fontWeight = FontWeight.SemiBold)
                        for (index in 0 until arrivalNotices.length()) {
                            val notice = arrivalNotices.optJSONObject(index) ?: continue
                            val message = notice.optString("message")
                            Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceVariant)) {
                                Column(Modifier.fillMaxWidth().padding(10.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                    Text("${notice.optString("customer_name")} · ${notice.optString("phone")}", fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
                                    Text(message, fontSize = 11.sp)
                                    TextButton(onClick = { copyShippingText(context, message) }) { Text("Copy arrival notice") }
                                    TextButton(onClick = { openShippingUrl(context, notice.optString("whatsapp_url")) }) { Text("Open WhatsApp") }
                                }
                            }
                        }
                    }

                    if (batchSales.isEmpty()) {
                        Text("The sale manifest could not be loaded. Refresh the page and reopen this batch.", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 11.sp)
                    }
                    batchSales.forEach { sale ->
                        val saleId = sale.optInt("id")
                        Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceVariant)) {
                            Column(Modifier.fillMaxWidth().padding(10.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                Text("${sale.optString("order_id")} · ${sale.optString("customer_name")}", fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
                                if (arrived) {
                                    Text("Actual shipping: ${shippingNaira(sale.optDouble("actual_shipping_cost"))}", fontSize = 11.sp)
                                    Text(if (sale.optBoolean("shipping_payment_settled")) "Shipping paid" else "Shipping outstanding", color = if (sale.optBoolean("shipping_payment_settled")) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.error, fontSize = 11.sp)
                                    if (!sale.optBoolean("shipping_payment_settled")) {
                                        Row(verticalAlignment = Alignment.CenterVertically) {
                                            Checkbox(
                                                checked = settlementConfirmations[saleId] == true,
                                                onCheckedChange = { settlementConfirmations[saleId] = it },
                                                enabled = api.writesAllowed()
                                            )
                                            Text("I confirmed this customer's shipping payment was received.", fontSize = 10.sp)
                                        }
                                        Button(
                                            onClick = {
                                                val key = "settle-$saleId"
                                                val op = operationIds[key] ?: UUID.randomUUID().toString().also { operationIds[key] = it }
                                                runTask("Shipping payment marked received") {
                                                    try {
                                                        withContext(Dispatchers.IO) { api.settleShipping(saleId, op) }
                                                        operationIds.remove(key)
                                                        refreshData()
                                                        selectedBatch = withContext(Dispatchers.IO) { api.batchDetail(batchId) }
                                                    } catch (error: ApiException) {
                                                        if (error.statusCode in 400..499) operationIds.remove(key)
                                                        throw error
                                                    }
                                                }
                                            },
                                            enabled = api.writesAllowed() && settlementConfirmations[saleId] == true,
                                            modifier = Modifier.fillMaxWidth()
                                        ) { Text("Confirm shipping paid") }
                                    }
                                } else {
                                    Text("Product balance: ${shippingNaira(sale.optDouble("product_balance"))}", fontSize = 11.sp)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

private fun latestAirRate(rates: JSONArray, type: String): JSONObject? {
    for (index in 0 until rates.length()) {
        val row = rates.optJSONObject(index) ?: continue
        if (row.optString("rate_type") == type) return row
    }
    return null
}

private fun latestSeaRateLabel(rates: JSONArray): String {
    val row = rates.optJSONObject(0) ?: return "System default ₦600,000.00 per CBM"
    return "${shippingNaira(row.optDouble("rate_per_cbm"))} per CBM · ${row.optString("month")}"
}

private fun latestAirRateLabel(rates: JSONArray, type: String): String {
    val row = latestAirRate(rates, type) ?: return "Not set"
    return "${shippingNaira(row.optDouble("rate_per_kg"))} per volumetric kg · ${row.optString("month")}"
}

private fun shippingModeLabel(mode: String): String = when (mode) {
    "air" -> "Normal & Sensitive Air"
    "air_express" -> "Express Air"
    else -> "Sea"
}

private fun shippingNaira(value: Double): String = "₦" + String.format(Locale.US, "%,.2f", value)

private fun copyShippingText(context: Context, value: String) {
    val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
    clipboard.setPrimaryClip(ClipData.newPlainText("OmaSales customer notice", value))
    Toast.makeText(context, "Message copied", Toast.LENGTH_SHORT).show()
}

private fun openShippingUrl(context: Context, value: String) {
    if (value.isBlank()) return
    runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(value))) }
        .onFailure { Toast.makeText(context, "Could not open WhatsApp link.", Toast.LENGTH_SHORT).show() }
}
