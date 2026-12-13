package com.omagroup.salesapp.preview

import android.content.ClipData
import android.content.Intent
import android.graphics.BitmapFactory
import android.os.CancellationSignal
import android.os.ParcelFileDescriptor
import android.print.PrintDocumentAdapter
import android.print.PrintDocumentInfo
import android.print.PrintManager
import android.print.PageRange
import androidx.core.content.FileProvider
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Print
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilterChip
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.text.font.FontWeight
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.io.FileOutputStream
import java.util.Locale

private enum class ReceiptFormat(val extension: String, val mimeType: String, val label: String) {
    PNG("png", "image/png", "Photo (PNG)"),
    JPG("jpg", "image/jpeg", "Photo (JPG)"),
    PDF("pdf", "application/pdf", "PDF")
}

@Composable
internal fun ReceiptDialog(
    api: OmaApi,
    saleId: Int,
    receiptLabel: String,
    initialAction: String,
    onDismiss: () -> Unit
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var format by remember(saleId, initialAction) {
        mutableStateOf(if (initialAction == "print") ReceiptFormat.PDF else ReceiptFormat.PNG)
    }
    var bytes by remember(saleId, format) { mutableStateOf<ByteArray?>(null) }
    var preview by remember(saleId, format) { mutableStateOf<android.graphics.Bitmap?>(null) }
    var loading by remember(saleId, format) { mutableStateOf(true) }
    var slow by remember(saleId, format) { mutableStateOf(false) }
    var error by remember(saleId, format) { mutableStateOf<String?>(null) }
    var actionLoading by remember { mutableStateOf(false) }
    var actionError by remember { mutableStateOf<String?>(null) }
    var retryKey by remember(saleId, format) { mutableStateOf(0) }

    LaunchedEffect(saleId, format, retryKey) {
        loading = true
        slow = false
        error = null
        actionError = null
        var slowJob: Job? = null
        slowJob = launch {
            delay(8_000)
            slow = true
        }
        try {
            val data = withContext(Dispatchers.IO) {
                when (format) {
                    ReceiptFormat.PNG -> api.saleReceiptImage(saleId, "png")
                    ReceiptFormat.JPG -> api.saleReceiptImage(saleId, "jpg")
                    ReceiptFormat.PDF -> api.saleReceiptPdf(saleId)
                }
            }
            bytes = data
            preview = if (format == ReceiptFormat.PDF) null else withContext(Dispatchers.IO) {
                BitmapFactory.decodeByteArray(data, 0, data.size)
            }
            if (format != ReceiptFormat.PDF && preview == null) {
                error = "The server returned a receipt image that this device could not read."
                bytes = null
            }
        } catch (failure: Exception) {
            bytes = null
            preview = null
            error = when (failure) {
                is ApiException -> failure.message ?: "The receipt could not be prepared."
                is java.net.SocketTimeoutException -> "The receipt request timed out. Check your connection and try again."
                is java.io.IOException -> "A network error interrupted the receipt download. Check your connection and try again."
                else -> failure.message?.takeIf { it.isNotBlank() } ?: "The receipt could not be prepared."
            }
        } finally {
            slowJob?.cancel()
            loading = false
        }
    }

    fun shareReceipt() {
        val data = bytes ?: return
        actionLoading = true
        actionError = null
        scope.launch {
            try {
                val filename = "receipt-${safeReceiptName(receiptLabel)}.${format.extension}"
                val file = withContext(Dispatchers.IO) {
                    val directory = File(context.cacheDir, "receipts").apply { mkdirs() }
                    File(directory, filename).apply { writeBytes(data) }
                }
                val uri = FileProvider.getUriForFile(
                    context,
                    "${context.packageName}.fileprovider",
                    file
                )
                val send = Intent(Intent.ACTION_SEND).apply {
                    type = format.mimeType
                    putExtra(Intent.EXTRA_STREAM, uri)
                    putExtra(Intent.EXTRA_SUBJECT, "OmaSales receipt $receiptLabel")
                    putExtra(Intent.EXTRA_TEXT, "Receipt $receiptLabel")
                    clipData = ClipData.newUri(context.contentResolver, "OmaSales receipt", uri)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
                context.startActivity(Intent.createChooser(send, "Share receipt"))
            } catch (failure: Exception) {
                actionError = "Could not open the sharing options: ${failure.message ?: "No compatible sharing app was found."}"
            } finally {
                actionLoading = false
            }
        }
    }

    fun printReceipt() {
        actionLoading = true
        actionError = null
        scope.launch {
            try {
                val pdf = withContext(Dispatchers.IO) {
                    if (format == ReceiptFormat.PDF) bytes ?: api.saleReceiptPdf(saleId)
                    else api.saleReceiptPdf(saleId)
                }
                withContext(Dispatchers.Main) {
                    val manager = context.getSystemService(android.content.Context.PRINT_SERVICE) as PrintManager
                    manager.print(
                        "OmaSales receipt $receiptLabel",
                        ReceiptPdfPrintAdapter(pdf, "receipt-${safeReceiptName(receiptLabel)}.pdf"),
                        android.print.PrintAttributes.Builder().build()
                    )
                    actionError = null
                }
            } catch (failure: Exception) {
                actionError = when (failure) {
                    is ApiException -> "Could not prepare the print copy: ${failure.message}"
                    is java.net.SocketTimeoutException -> "Preparing the print copy timed out. Please try again."
                    else -> "Could not open printing: ${failure.message ?: "Please try again."}"
                }
            } finally {
                actionLoading = false
            }
        }
    }

    AlertDialog(
        onDismissRequest = { if (!actionLoading) onDismiss() },
        title = {
            Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text("Sale receipt", fontWeight = FontWeight.Bold)
                Text(receiptLabel, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        },
        text = {
            Column(
                modifier = Modifier.fillMaxWidth().heightIn(max = 520.dp).verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                Text("Choose a format", style = MaterialTheme.typography.labelLarge)
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    ReceiptFormat.values().forEach { option ->
                        FilterChip(
                            selected = format == option,
                            onClick = { if (!loading && !actionLoading && format != option) format = option },
                            label = { Text(option.label) },
                            enabled = !loading && !actionLoading
                        )
                    }
                }
                when {
                    loading -> Row(
                        modifier = Modifier.fillMaxWidth().padding(vertical = 14.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp)
                    ) {
                        CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.5.dp)
                        Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                            Text("Preparing receipt…")
                            if (slow) Text(
                                "The server may be waking up. This can take up to a minute.",
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                style = MaterialTheme.typography.bodySmall
                            )
                        }
                    }
                    error != null -> Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text(
                            error!!,
                            Modifier.semantics { contentDescription = "Receipt preparation error" },
                            color = MaterialTheme.colorScheme.error
                        )
                        OutlinedButton(onClick = { retryKey++ }) { Text("Try again") }
                    }
                    format == ReceiptFormat.PDF -> Text(
                        "Your server-generated PDF receipt is ready. It uses the same verified receipt details as the photo versions.",
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                    preview != null -> Image(
                        bitmap = preview!!.asImageBitmap(),
                        contentDescription = "Receipt preview",
                        modifier = Modifier.fillMaxWidth().heightIn(max = 340.dp),
                        contentScale = androidx.compose.ui.layout.ContentScale.Fit
                    )
                }
                if (actionError != null) Text(actionError!!, color = MaterialTheme.colorScheme.error)
            }
        },
        confirmButton = {
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                OutlinedButton(
                    onClick = { printReceipt() },
                    enabled = bytes != null && !loading && !actionLoading,
                    modifier = Modifier.semantics { contentDescription = "Print receipt" }
                ) {
                    if (actionLoading) CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
                    else Icon(Icons.Rounded.Print, contentDescription = null)
                    Text("Print")
                }
                Button(
                    onClick = { shareReceipt() },
                    enabled = bytes != null && !loading && !actionLoading,
                    modifier = Modifier.semantics { contentDescription = "Share receipt" }
                ) {
                    if (actionLoading) CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
                    else Icon(Icons.Rounded.Share, contentDescription = null)
                    Text("Share")
                }
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss, enabled = !actionLoading) { Text("Close") }
        }
    )
}

private fun safeReceiptName(value: String): String =
    value.trim().replace(Regex("[^A-Za-z0-9._-]+"), "-").trim('-').ifBlank { "sale" }

private class ReceiptPdfPrintAdapter(
    private val pdf: ByteArray,
    private val documentName: String
) : PrintDocumentAdapter() {
    override fun onLayout(
        oldAttributes: android.print.PrintAttributes?,
        newAttributes: android.print.PrintAttributes?,
        cancellationSignal: CancellationSignal,
        callback: LayoutResultCallback,
        extras: android.os.Bundle?
    ) {
        if (cancellationSignal.isCanceled) {
            callback.onLayoutCancelled()
            return
        }
        val info = PrintDocumentInfo.Builder(documentName)
            .setContentType(PrintDocumentInfo.CONTENT_TYPE_DOCUMENT)
            .setPageCount(PrintDocumentInfo.PAGE_COUNT_UNKNOWN)
            .build()
        callback.onLayoutFinished(info, true)
    }

    override fun onWrite(
        pages: Array<out PageRange>,
        destination: ParcelFileDescriptor,
        cancellationSignal: CancellationSignal,
        callback: WriteResultCallback
    ) {
        if (cancellationSignal.isCanceled) {
            callback.onWriteCancelled()
            return
        }
        try {
            FileOutputStream(destination.fileDescriptor).use { output ->
                output.write(pdf)
                output.flush()
            }
            callback.onWriteFinished(arrayOf(PageRange.ALL_PAGES))
        } catch (failure: Exception) {
            callback.onWriteFailed(failure.message ?: "Could not write the receipt PDF.")
        }
    }
}
