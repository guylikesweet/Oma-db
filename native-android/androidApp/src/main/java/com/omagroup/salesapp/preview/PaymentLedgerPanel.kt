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
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.Checkbox
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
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

@Composable
internal fun PaymentLedgerPanel(
    api: OmaApi,
    sale: JSONObject,
    isAdmin: Boolean,
    runTask: (String?, suspend () -> Unit) -> Unit,
    onSaleUpdated: suspend (JSONObject) -> Unit
) {
    val saleId = sale.optInt("id")
    val context = LocalContext.current
    var ledger by remember(saleId) { mutableStateOf<JSONObject?>(null) }
    var amount by remember(saleId) { mutableStateOf("") }
    var reference by remember(saleId) { mutableStateOf("") }
    var sessionId by remember(saleId) { mutableStateOf("") }
    var notes by remember(saleId) { mutableStateOf("") }
    var transferChecked by remember(saleId) { mutableStateOf(false) }
    var voidReason by remember(saleId) { mutableStateOf("") }

    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text("Payment ledger", fontWeight = FontWeight.Bold, fontSize = 14.sp)
        Text(
            "Verified bank-transfer records, outstanding balance and correction history are loaded directly from the server.",
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            fontSize = 11.sp
        )
        OutlinedButton(
            onClick = {
                runTask(null) {
                    ledger = withContext(Dispatchers.IO) { api.salePayments(saleId) }
                }
            },
            modifier = Modifier.fillMaxWidth()
        ) { Text(if (ledger == null) "Load payment ledger" else "Refresh payment ledger") }

        ledger?.let { data ->
            val paid = data.optDouble("amount_paid")
            val outstanding = data.optDouble("outstanding")
            val minimum = data.optDouble("minimum_first_payment")
            val payments = data.optJSONArray("payments") ?: JSONArray()
            val activeCount = (0 until payments.length()).count { index ->
                payments.optJSONObject(index)?.optString("voided_at").isNullOrBlank()
            }
            Card(
                modifier = Modifier.fillMaxWidth(),
                colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceVariant),
                shape = RoundedCornerShape(14.dp)
            ) {
                Column(Modifier.fillMaxWidth().padding(12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text("Order ${data.optString("order_id")}", fontWeight = FontWeight.SemiBold)
                    Text("Product total: ${paymentNaira(data.optDouble("total"))}")
                    Text("Verified paid: ${paymentNaira(paid)}", color = MaterialTheme.colorScheme.primary)
                    Text("Outstanding: ${paymentNaira(outstanding)}", fontWeight = FontWeight.Bold)
                    if (minimum > 0) Text("Minimum first payment: ${paymentNaira(minimum)}", fontSize = 11.sp)
                    Text("Active payment stages: $activeCount of 3", fontSize = 11.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }

            if (isAdmin && api.writesAllowed() && activeCount > 0) {
                OutlinedTextField(
                    value = voidReason,
                    onValueChange = { voidReason = it },
                    label = { Text("Correction reason (10–500 characters)") },
                    modifier = Modifier.fillMaxWidth(),
                    minLines = 2
                )
            }

            if (paid > 0 && sale.optString("order_status") != "Cancelled" && sale.optString("payment_status") != "Refunded") {
                val safeOrderId = data.optString("order_id").ifBlank { saleId.toString() }
                    .replace(Regex("[^A-Za-z0-9._-]"), "_")
                OutlinedButton(
                    onClick = {
                        runTask("Server-generated order receipt saved to Downloads/OmaSales") {
                            val bytes = withContext(Dispatchers.IO) { api.saleReceiptPdf(saleId) }
                            val uri = withContext(Dispatchers.IO) {
                                saveReceiptToDownloads(context, "receipt-$safeOrderId.pdf", "application/pdf", bytes)
                            }
                            openSavedReceipt(context, uri, "application/pdf")
                        }
                    },
                    modifier = Modifier.fillMaxWidth()
                ) { Text("Save and open order receipt PDF") }
            }

            if (payments.length() == 0) {
                Text("No payment records have been recorded for this order.", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 12.sp)
            } else {
                for (index in 0 until payments.length()) {
                    val item = payments.optJSONObject(index) ?: JSONObject()
                    val voided = !item.optString("voided_at").isNullOrBlank()
                    Card(
                        modifier = Modifier.fillMaxWidth(),
                        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
                        shape = RoundedCornerShape(12.dp)
                    ) {
                        Column(Modifier.fillMaxWidth().padding(11.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Text(paymentNaira(item.optDouble("amount")), Modifier.weight(1f), fontWeight = FontWeight.Bold)
                                Text(if (voided) "VOIDED" else "VERIFIED", color = if (voided) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.primary, fontSize = 10.sp, fontWeight = FontWeight.Bold)
                            }
                            Text("Reference: ${item.optString("transaction_reference").ifBlank { "—" }}", fontSize = 11.sp)
                            if (item.optString("session_id").isNotBlank()) Text("Session ID: ${item.optString("session_id")}", fontSize = 11.sp)
                            Text("Received: ${item.optString("received_at").ifBlank { "—" }} · By: ${item.optString("verified_by").ifBlank { "—" }}", fontSize = 10.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            if (voided) Text("Correction: ${item.optString("void_reason")}", color = MaterialTheme.colorScheme.error, fontSize = 11.sp)
                            if (!voided) {
                                OutlinedButton(
                                    onClick = {
                                        runTask("Server-generated payment receipt saved to Downloads/OmaSales") {
                                            val bytes = withContext(Dispatchers.IO) {
                                                api.paymentReceiptPng(saleId, item.optInt("id"))
                                            }
                                            val uri = withContext(Dispatchers.IO) {
                                                saveReceiptToDownloads(context, "payment-receipt-${item.optInt("id")}.png", "image/png", bytes)
                                            }
                                            openSavedReceipt(context, uri, "image/png")
                                        }
                                    },
                                    modifier = Modifier.fillMaxWidth()
                                ) { Text("Save and open payment receipt") }
                            }
                            if (!voided && isAdmin && api.writesAllowed()) {
                                OutlinedButton(
                                    onClick = {
                                        runTask("Payment voided with an audit record") {
                                            withContext(Dispatchers.IO) { api.voidSalePayment(saleId, item.optInt("id"), voidReason) }
                                            ledger = withContext(Dispatchers.IO) { api.salePayments(saleId) }
                                            onSaleUpdated(withContext(Dispatchers.IO) { api.saleDetail(saleId) })
                                            voidReason = ""
                                        }
                                    },
                                    enabled = voidReason.trim().length in 10..500,
                                    modifier = Modifier.fillMaxWidth()
                                ) { Text("Void this payment") }
                            }
                        }
                    }
                }
            }

            val preorderActive = sale.optString("sale_type", "preorder") != "stock" &&
                sale.optString("order_status") != "Cancelled" &&
                sale.optString("payment_status") != "Refunded"
            val canRecord = api.writesAllowed() && preorderActive && outstanding > 0 &&
                activeCount < 3 && (amount.toBigDecimalOrNull()?.let { entered ->
                    entered > BigDecimal.ZERO && entered <= BigDecimal.valueOf(outstanding) &&
                        (paid > 0 || minimum <= 0 || entered >= BigDecimal.valueOf(minimum))
                } ?: false) && reference.isNotBlank() && transferChecked

            if (preorderActive && outstanding > 0 && activeCount < 3) {
                Text("Record a verified bank transfer", fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
                OutlinedTextField(
                    value = amount,
                    onValueChange = { amount = it.filter { char -> char.isDigit() || char == '.' } },
                    label = { Text("Amount (₦)") },
                    modifier = Modifier.fillMaxWidth(),
                    singleLine = true
                )
                OutlinedTextField(
                    value = reference,
                    onValueChange = { reference = it },
                    label = { Text("Bank transaction reference *") },
                    modifier = Modifier.fillMaxWidth(),
                    singleLine = true
                )
                OutlinedTextField(
                    value = sessionId,
                    onValueChange = { sessionId = it },
                    label = { Text("Session ID (optional)") },
                    modifier = Modifier.fillMaxWidth(),
                    singleLine = true
                )
                OutlinedTextField(
                    value = notes,
                    onValueChange = { notes = it },
                    label = { Text("Notes (optional)") },
                    modifier = Modifier.fillMaxWidth(),
                    minLines = 2
                )
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Checkbox(checked = transferChecked, onCheckedChange = { transferChecked = it })
                    Text("I have checked this transfer against the bank record.", fontSize = 11.sp)
                }
                Button(
                    onClick = {
                        runTask("Payment recorded and verified") {
                            withContext(Dispatchers.IO) {
                                api.recordSalePayment(saleId, amount, reference, sessionId, notes)
                            }
                            ledger = withContext(Dispatchers.IO) { api.salePayments(saleId) }
                            onSaleUpdated(withContext(Dispatchers.IO) { api.saleDetail(saleId) })
                            amount = ""
                            reference = ""
                            sessionId = ""
                            notes = ""
                            transferChecked = false
                        }
                    },
                    enabled = canRecord,
                    modifier = Modifier.fillMaxWidth()
                ) { Text("Record verified payment") }
                if (!api.writesAllowed()) {
                    Text("Payments are disabled in production read-only preview. Use a staging API to test recording.", color = MaterialTheme.colorScheme.error, fontSize = 11.sp)
                }
                Text("The server enforces the first-payment minimum, maximum of three active stages, duplicate reference/session checks and outstanding balance.", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 10.sp)
            } else if (activeCount >= 3 && outstanding > 0) {
                Text("This order has reached the maximum of three active payment stages.", color = MaterialTheme.colorScheme.error, fontSize = 11.sp)
            }
        }
    }
}

private fun paymentNaira(value: Double): String = "₦" + String.format(Locale.US, "%,.2f", value)

private fun saveReceiptToDownloads(
    context: Context, filename: String, mimeType: String, bytes: ByteArray
): Uri {
    val values = ContentValues().apply {
        put(MediaStore.MediaColumns.DISPLAY_NAME, filename)
        put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
        put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS + "/OmaSales")
        put(MediaStore.MediaColumns.IS_PENDING, 1)
    }
    val uri = context.contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
        ?: error("Could not create the receipt file.")
    try {
        context.contentResolver.openOutputStream(uri)?.use { it.write(bytes) }
            ?: error("Could not write the receipt file.")
        context.contentResolver.update(
            uri, ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) },
            null, null
        )
        return uri
    } catch (error: Exception) {
        context.contentResolver.delete(uri, null, null)
        throw error
    }
}

private fun openSavedReceipt(context: Context, uri: Uri, mimeType: String) {
    val viewIntent = Intent(Intent.ACTION_VIEW).apply {
        setDataAndType(uri, mimeType)
        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }
    context.startActivity(Intent.createChooser(viewIntent, "Open receipt"))
}
