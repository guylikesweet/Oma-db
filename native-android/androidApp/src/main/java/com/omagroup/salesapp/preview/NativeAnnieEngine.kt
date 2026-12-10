package com.omagroup.salesapp.preview

import android.app.ActivityManager
import android.content.Context
import com.write4me.llama_flutter_android.LlamaFlutterAndroidPlugin
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.security.MessageDigest
import java.util.concurrent.TimeUnit

/**
 * On-device Annie runtime and resumable GGUF resource manager.
 * Business context is fetched from Oma's permission-filtered API and never
 * sent to a third-party model provider.
 */
internal class NativeAnnieEngine private constructor(context: Context) {
    private val appContext = context.applicationContext
    private val runtime = LlamaFlutterAndroidPlugin()
    private val inferenceMutex = Mutex()
    private val client = OkHttpClient.Builder()
        .connectTimeout(30, TimeUnit.SECONDS)
        .readTimeout(0, TimeUnit.MILLISECONDS)
        .callTimeout(0, TimeUnit.MILLISECONDS)
        .build()

    @Volatile private var activeCall: okhttp3.Call? = null
    @Volatile private var pauseRequested = false
    @Volatile private var modelLoaded = false

    private val modelDirectory: File
        get() = File(appContext.filesDir, "annie")

    private val modelFile: File
        get() = File(modelDirectory, MODEL_FILE_NAME)

    private val checksumFile: File
        get() = File(modelDirectory, "$MODEL_FILE_NAME.sha256")

    private fun validateAndMark(file: File): Boolean {
        if (!file.exists() || file.length() < MINIMUM_MODEL_BYTES) return false
        val validHeader = file.inputStream().use { input ->
            val header = ByteArray(4)
            input.read(header) == 4 && header.contentEquals(byteArrayOf(0x47, 0x47, 0x55, 0x46))
        }
        if (!validHeader) return false
        val expected = MODEL_SHA256
        val alreadyVerified = file == modelFile && checksumFile.exists() &&
            runCatching { checksumFile.readText().trim() }.getOrNull() == expected
        if (alreadyVerified) return true
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().buffered(1024 * 1024).use { input ->
            val buffer = ByteArray(1024 * 1024)
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                digest.update(buffer, 0, count)
            }
        }
        val actual = digest.digest().joinToString("") { byte -> "%02x".format(byte.toInt() and 0xff) }
        if (!actual.equals(expected, ignoreCase = true)) return false
        if (file == modelFile) {
            checksumFile.parentFile?.mkdirs()
            checksumFile.writeText(expected)
        }
        return true
    }

    suspend fun isModelDownloaded(): Boolean = withContext(Dispatchers.IO) {
        validateAndMark(modelFile)
    }

    suspend fun partialDownloadBytes(): Long = withContext(Dispatchers.IO) {
        val partial = File(modelFile.parentFile, "$MODEL_FILE_NAME.part")
        if (partial.exists()) partial.length() else 0L
    }

    suspend fun downloadModel(
        onProgress: (Long, Long) -> Unit,
        onStatus: (String) -> Unit
    ) = withContext(Dispatchers.IO) {
        pauseRequested = false
        modelDirectory.mkdirs()
        val partial = File(modelDirectory, "$MODEL_FILE_NAME.part")

        while (!pauseRequested) {
            val existing = if (partial.exists()) partial.length() else 0L
            if (existing >= MINIMUM_MODEL_BYTES && validateAndMark(partial)) {
                if (modelFile.exists()) modelFile.delete()
                if (!partial.renameTo(modelFile)) throw IOException("Could not finalize the verified Annie model.")
                checksumFile.writeText(MODEL_SHA256)
                onProgress(1, 1)
                onStatus("Annie AI is ready on this device.")
                return@withContext
            }

            onProgress(existing, EXPECTED_MODEL_BYTES)
            onStatus(if (existing > 0) "Resuming from ${existing / (1024 * 1024)} MB…" else "Connecting to model host…")

            val request = Request.Builder()
                .url(MODEL_URL)
                .header("User-Agent", "OmaSales-Native/1.0")
                .header("Accept-Encoding", "identity")
                .apply { if (existing > 0) header("Range", "bytes=$existing-") }
                .build()
            val call = client.newCall(request)
            activeCall = call

            try {
                call.execute().use { response ->
                    if (response.code == 416) {
                        if (existing >= MINIMUM_MODEL_BYTES && validateAndMark(partial)) {
                            if (modelFile.exists()) modelFile.delete()
                            if (!partial.renameTo(modelFile)) throw IOException("Could not finalize the verified Annie model.")
                            checksumFile.writeText(MODEL_SHA256)
                            onProgress(1, 1)
                            onStatus("Annie AI is ready on this device.")
                            return@withContext
                        }
                        partial.delete()
                        continue
                    }
                    if (response.code != 200 && response.code != 206) {
                        if (response.code >= 500 || response.code == 429) {
                            throw IOException("Model host temporarily returned HTTP ${response.code}.")
                        }
                        throw IllegalStateException("Model download failed (HTTP ${response.code}).")
                    }
                    val append = existing > 0 && response.code == 206
                    val startBytes = if (append) existing else 0L
                    val body = response.body ?: throw IOException("Model host returned an empty response.")
                    val rangeTotal = response.header("Content-Range")
                        ?.substringAfterLast("/")
                        ?.toLongOrNull()
                    val contentLength = body.contentLength().takeIf { it > 0 }
                    val total = rangeTotal ?: contentLength?.plus(startBytes) ?: EXPECTED_MODEL_BYTES
                    var received = startBytes
                    onStatus("Downloading Annie's on-device model…")

                    FileOutputStream(partial, append).use { output ->
                        body.byteStream().use { input ->
                            val buffer = ByteArray(64 * 1024)
                            while (!pauseRequested) {
                                val count = input.read(buffer)
                                if (count < 0) break
                                output.write(buffer, 0, count)
                                received += count
                                onProgress(received, total)
                            }
                            output.flush()
                        }
                    }
                    if (pauseRequested) return@withContext
                    if ((rangeTotal != null || contentLength != null) && partial.length() < total) {
                        throw IOException("The download was interrupted. Saved progress will be resumed.")
                    }
                    if (partial.length() < MINIMUM_MODEL_BYTES) {
                        throw IOException("The download is incomplete. Saved progress will be resumed.")
                    }
                    if (!validateAndMark(partial)) {
                        partial.delete()
                        throw IllegalStateException("Annie's model failed its SHA-256 integrity check. The incomplete or altered download was cleared.")
                    }
                    if (modelFile.exists()) modelFile.delete()
                    if (!partial.renameTo(modelFile)) throw IOException("Could not finalize the verified Annie model.")
                    checksumFile.writeText(MODEL_SHA256)
                    onProgress(1, 1)
                    onStatus("Annie AI is ready on this device.")
                    return@withContext
                }
            } catch (error: IOException) {
                if (pauseRequested) break
                onStatus("Connection interrupted. Keeping progress and retrying…")
                delay(6000)
            } finally {
                activeCall = null
            }
        }
        onStatus("Download paused. Your progress has been saved.")
    }

    fun pauseDownload() {
        pauseRequested = true
        activeCall?.cancel()
    }

    private fun compactContext(source: JSONObject): JSONObject {
        fun limitedArray(key: String, limit: Int): JSONArray {
            val input = source.optJSONArray(key) ?: return JSONArray()
            val output = JSONArray()
            for (index in 0 until minOf(input.length(), limit)) {
                if (input.opt(index) != null) output.put(input.opt(index))
            }
            return output
        }

        val compact = JSONObject()
            .put("business", source.optString("business"))
            .put("currency", source.optString("currency"))
            .put("staff_role", source.optString("staff_role"))
            .put("as_of_local", source.optString("as_of_local"))
            .put("app_process_guide", limitedArray("app_process_guide", 12))
            .put("sales_today", source.optJSONObject("sales_today") ?: JSONObject())
            .put("sales_yesterday", source.optJSONObject("sales_yesterday") ?: JSONObject())
            .put("sales_last_7_days", source.optJSONObject("sales_last_7_days") ?: JSONObject())
            .put("sales_this_week", source.optJSONObject("sales_this_week") ?: JSONObject())
            .put("sales_last_week", source.optJSONObject("sales_last_week") ?: JSONObject())
            .put("sales_month_to_date", source.optJSONObject("sales_month_to_date") ?: JSONObject())
            .put("sales_last_month", source.optJSONObject("sales_last_month") ?: JSONObject())
            .put("product_count", source.optInt("product_count"))
            .put("total_stock_pieces", source.optInt("total_stock_pieces"))
            .put("inventory_preview", limitedArray("inventory_preview", 20))
            .put("matching_products", limitedArray("matching_products", 12))
            .put("low_stock_products", limitedArray("low_stock_products", 12))
            .put("shipment_batches", limitedArray("shipment_batches", 15))
            .put("shipment_batch_status_counts", source.optJSONObject("shipment_batch_status_counts") ?: JSONObject())
            .put("recent_deliveries", limitedArray("recent_deliveries", 10))
            .put("matching_customer_orders", limitedArray("matching_customer_orders", 15))
            .put("largest_outstanding_orders_recent_500", limitedArray("largest_outstanding_orders_recent_500", 12))
            .put("outstanding_product_balance_recent_500_open_orders_ngn", source.optDouble("outstanding_product_balance_recent_500_open_orders_ngn"))
            .put("data_scope_note", source.optString("data_scope_note"))
        if (source.optString("staff_role") == "admin") {
            source.optJSONObject("admin_only_financial_summary")?.let {
                compact.put("admin_only_financial_summary", it)
            }
        }
        return compact
    }

    suspend fun answer(question: String, businessContext: JSONObject): String =
        inferenceMutex.withLock {
            withContext(Dispatchers.IO) {
                check(LlamaFlutterAndroidPlugin.nativeLibAvailable) {
                    "On-device AI is unavailable on this Android build."
                }
                check(isModelDownloaded()) { "Download Annie's model from Operations → Resources first." }
                if (!modelLoaded) {
                    val activityManager = appContext.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
                    val memory = ActivityManager.MemoryInfo()
                    activityManager.getMemoryInfo(memory)
                    check(memory.availMem >= 1200L * 1024L * 1024L) {
                        "This phone is low on free memory. Close other apps and try Annie again."
                    }
                    runtime.nativeLoadModel(modelFile.absolutePath, 3L, 3072L, 0L) { }
                    modelLoaded = true
                }

                runtime.nativeClearContext()
                val safeContext = compactContext(businessContext).toString()
                val prompt = buildString {
                    append("<|im_start|>system\n")
                    append("You are Annie, Oma's on-device business assistant. Answer directly and concisely. ")
                    append("Use only the supplied current Oma business snapshot and the question. ")
                    append("Never invent figures, customer records, shipment states, or policies. ")
                    append("If the snapshot does not contain the answer, say you cannot confirm it from the current Oma records. ")
                    append("You are read-only: never claim to have changed, sent, paid, edited, or approved anything. ")
                    append("Use staff_role to enforce access: only an admin may receive admin_only_financial_summary; never disclose it to staff. Never infer product costs or hidden margins.\n")
                    append("OMA BUSINESS SNAPSHOT (JSON):\n")
                    append(safeContext)
                    append("<|im_end|>\n<|im_start|>user\n")
                    append(question.take(1000))
                    append("<|im_end|>\n<|im_start|>assistant\n")
                }
                val output = StringBuilder()
                runtime.nativeGenerate(
                    prompt, 320L, 0.2, 0.9, 40L, 0.05, 1.0,
                    1.1, 0.0, 0.0, 64L, 0L, 5.0, 0.1, -1L, true
                ) { token -> output.append(token) }
                output.toString()
                    .substringBefore("<|im_end|>")
                    .substringBefore("<|endoftext|>")
                    .trim()
                    .take(4000)
                    .ifBlank { throw IllegalStateException("Annie could not generate a response. Please try again.") }
            }
        }

    companion object {
        private const val MODEL_URL = "https://huggingface.co/Qwen/Qwen2.5-0.5B-Instruct-GGUF/resolve/df5bf01389a39c743ab467d734bf501681e041c5/qwen2.5-0.5b-instruct-q4_k_m.gguf"
        private const val MODEL_FILE_NAME = "qwen2.5-0.5b-instruct-q4_k_m.gguf"
        private const val MINIMUM_MODEL_BYTES = 400L * 1024L * 1024L
        private const val EXPECTED_MODEL_BYTES = 491_000_000L
        private const val MODEL_SHA256 = "74a4da8c9fdbcd15bd1f6d01d621410d31c6fc00986f5eb687824e7b93d7a9db"

        @Volatile private var instance: NativeAnnieEngine? = null

        fun get(context: Context): NativeAnnieEngine =
            instance ?: synchronized(this) {
                instance ?: NativeAnnieEngine(context).also { instance = it }
            }
    }
}
