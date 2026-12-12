package com.omagroup.salesapp.preview

import android.content.Context
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

internal object NativeOfflineStore {
    private const val QUEUE_KEY = "native_offline_sale_queue_v1"
    private const val CURSOR_KEY = "native_offline_sync_cursor_v1"
    private const val CHANGES_KEY = "native_offline_sync_changes_v1"
    private const val SNAPSHOT_KEY = "native_offline_sync_snapshot_v1"
    private const val LAST_SYNC_KEY = "native_offline_sync_last_at_v1"

    private fun scopedKey(base: String, ownerUserId: Int): String {
        require(ownerUserId > 0) { "Offline sync data must be scoped to a signed-in staff account." }
        return "${base}_${ownerUserId}"
    }

    fun enqueueSale(context: Context, payload: JSONObject, ownerUserId: Int) {
        require(ownerUserId > 0) { "Offline sale must be bound to the signed-in staff account." }
        val queue = queue(context)
        val operationId = payload.optString("operation_id")
        require(operationId.length in 8..64) { "Offline sale needs a stable server idempotency key." }
        if ((0 until queue.length()).any {
                val existing = queue.optJSONObject(it)
                existing != null && existing.optInt("owner_user_id") == ownerUserId && existing.optString("operation_id") == operationId
            }) return
        val safePayload = JSONObject(payload.toString()).put("offline_origin", true)
        queue.put(JSONObject()
            .put("operation_id", operationId)
            .put("owner_user_id", ownerUserId)
            .put("payload", safePayload)
            .put("status", "pending")
            .put("error", JSONObject.NULL)
            .put("queued_at", System.currentTimeMillis()))
        TokenVault.saveSecureValueDurable(context, QUEUE_KEY, queue.toString())
    }

    fun queue(context: Context): JSONArray =
        runCatching { JSONArray(TokenVault.readSecureValue(context, QUEUE_KEY) ?: "[]") }
            .getOrElse { JSONArray() }

    fun saveQueue(context: Context, queue: JSONArray) {
        TokenVault.saveSecureValueDurable(context, QUEUE_KEY, queue.toString())
    }

    fun cursor(context: Context, ownerUserId: Int): Long =
        TokenVault.readSecureValue(context, scopedKey(CURSOR_KEY, ownerUserId))?.toLongOrNull()?.coerceAtLeast(0L) ?: 0L

    fun saveCursor(context: Context, cursor: Long, ownerUserId: Int) {
        TokenVault.saveSecureValueDurable(context, scopedKey(CURSOR_KEY, ownerUserId), cursor.coerceAtLeast(0L).toString())
    }

    fun changes(context: Context, ownerUserId: Int): JSONArray =
        runCatching { JSONArray(TokenVault.readSecureValue(context, scopedKey(CHANGES_KEY, ownerUserId)) ?: "[]") }
            .getOrElse { JSONArray() }

    fun appendChanges(context: Context, incoming: JSONArray, ownerUserId: Int) {
        val existing = changes(context, ownerUserId)
        for (i in 0 until incoming.length()) existing.put(incoming.opt(i))
        val trimmed = JSONArray()
        val start = (existing.length() - 2000).coerceAtLeast(0)
        for (i in start until existing.length()) trimmed.put(existing.opt(i))
        TokenVault.saveSecureValueDurable(context, scopedKey(CHANGES_KEY, ownerUserId), trimmed.toString())
    }

    fun saveSnapshot(context: Context, snapshot: JSONObject) {
        val ownerUserId = snapshot.optInt("owner_user_id", 0)
        require(ownerUserId > 0) { "Offline snapshots must be scoped to a signed-in staff account." }
        TokenVault.saveSecureValueDurable(context, scopedKey(SNAPSHOT_KEY, ownerUserId), snapshot.toString())
        TokenVault.saveSecureValueDurable(context, scopedKey(LAST_SYNC_KEY, ownerUserId), System.currentTimeMillis().toString())
    }

    fun snapshot(context: Context, ownerUserId: Int): JSONObject {
        if (ownerUserId <= 0) return JSONObject()
        return runCatching {
            val snapshot = JSONObject(TokenVault.readSecureValue(context, scopedKey(SNAPSHOT_KEY, ownerUserId)) ?: "{}")
            if (snapshot.optInt("owner_user_id", 0) == ownerUserId) snapshot else JSONObject()
        }.getOrElse { JSONObject() }
    }

    fun lastSync(context: Context, ownerUserId: Int): Long =
        TokenVault.readSecureValue(context, scopedKey(LAST_SYNC_KEY, ownerUserId))?.toLongOrNull() ?: 0L

    fun pendingCount(context: Context): Int {
        val rows = queue(context)
        return (0 until rows.length()).count { rows.optJSONObject(it)?.optString("status") == "pending" }
    }

    fun conflictCount(context: Context): Int {
        val rows = queue(context)
        return (0 until rows.length()).count {
            val status = rows.optJSONObject(it)?.optString("status")
            status == "conflict" || status == "account_mismatch"
        }
    }
}

internal data class NativeSyncResult(
    val syncedSales: Int,
    val pendingSales: Int,
    val conflicts: Int,
    val changesReceived: Int,
    val cursor: Long,
    val message: String,
    val retryable: Boolean
)

internal object NativeOfflineSync {
    suspend fun run(context: Context, api: OmaApi): NativeSyncResult = withContext(Dispatchers.IO) {
        var synced = 0
        var changesReceived = 0
        var cursor = 0L
        var retryable = false
        var message = "Sync completed."
        val currentUserId = try {
            api.me().optInt("id", 0)
        } catch (error: Exception) {
            return@withContext NativeSyncResult(
                syncedSales = 0,
                pendingSales = NativeOfflineStore.pendingCount(context),
                conflicts = NativeOfflineStore.conflictCount(context),
                changesReceived = 0,
                cursor = cursor,
                message = error.message ?: "Could not verify the signed-in account before syncing.",
                retryable = true
            )
        }
        if (currentUserId <= 0) {
            return@withContext NativeSyncResult(
                syncedSales = 0,
                pendingSales = NativeOfflineStore.pendingCount(context),
                conflicts = NativeOfflineStore.conflictCount(context),
                changesReceived = 0,
                cursor = cursor,
                message = "Could not verify the signed-in staff account. Pending sales were not sent.",
                retryable = true
            )
        }

        cursor = NativeOfflineStore.cursor(context, currentUserId)
        val queue = NativeOfflineStore.queue(context)
        val retained = JSONArray()
        for (index in 0 until queue.length()) {
            val entry = queue.optJSONObject(index) ?: continue
            if (entry.optString("status") == "conflict") {
                retained.put(entry)
                continue
            }
            val ownerUserId = entry.optInt("owner_user_id", 0)
            if (ownerUserId != currentUserId) {
                retained.put(entry.put("status", "account_mismatch")
                    .put("error", "This sale belongs to another staff account. Sign in as the original account to sync it."))
                continue
            }
            if (entry.optString("status") == "account_mismatch") {
                entry.put("status", "pending").put("error", JSONObject.NULL)
            }
            val payload = entry.optJSONObject("payload")
            if (payload == null) {
                retained.put(entry.put("status", "conflict").put("error", "Queued sale payload is missing."))
                continue
            }
            try {
                api.replayQueuedSale(payload)
                synced++
            } catch (error: ApiException) {
                if (error.statusCode == 401 || error.statusCode == 403) {
                    retained.put(entry)
                    message = error.message ?: "Sign in again to continue syncing."
                    retryable = error.statusCode == 401
                    for (rest in index + 1 until queue.length()) retained.put(queue.opt(rest))
                    break
                }
                if (error.statusCode in 400..499 && error.statusCode != 408 && error.statusCode != 429) {
                    retained.put(entry.put("status", "conflict").put("error", error.message ?: "Server rejected this sale."))
                    continue
                }
                retained.put(entry)
                message = error.message ?: "Sale sync failed. It will retry."
                retryable = true
                for (rest in index + 1 until queue.length()) retained.put(queue.opt(rest))
                break
            } catch (error: Exception) {
                retained.put(entry)
                message = error.message ?: "Connection interrupted. Pending sales remain saved."
                retryable = true
                for (rest in index + 1 until queue.length()) retained.put(queue.opt(rest))
                break
            }
        }
        NativeOfflineStore.saveQueue(context, retained)

        try {
            var hasMore = true
            var pages = 0
            while (hasMore && pages < 20) {
                val page = api.syncChanges(cursor, 500)
                val changes = page.optJSONArray("changes") ?: JSONArray()
                NativeOfflineStore.appendChanges(context, changes, currentUserId)
                changesReceived += changes.length()
                cursor = page.optLong("next_cursor", cursor).coerceAtLeast(cursor)
                NativeOfflineStore.saveCursor(context, cursor, currentUserId)
                hasMore = page.optBoolean("has_more")
                pages++
            }
            if (hasMore) {
                retryable = true
                message = "More change-feed pages remain. Sync will continue automatically."
            }
            val previousSnapshot = NativeOfflineStore.snapshot(context, currentUserId)
            fun safeArray(key: String, block: () -> JSONArray): JSONArray =
                runCatching(block).getOrElse {
                    retryable = true
                    if (message == "Sync completed.") message = "Some business data could not be refreshed; the previous cached data was kept."
                    previousSnapshot.optJSONArray(key) ?: JSONArray()
                }
            fun safeObject(key: String, block: () -> JSONObject): JSONObject =
                runCatching(block).getOrElse {
                    retryable = true
                    if (message == "Sync completed.") message = "Some business data could not be refreshed; the previous cached data was kept."
                    previousSnapshot.optJSONObject(key) ?: JSONObject()
                }
            val snapshot = JSONObject()
                .put("owner_user_id", currentUserId)
                .put("products", safeArray("products") { api.products() })
                .put("sales", safeArray("sales") { api.sales(limit = 100) })
                .put("batches", safeArray("batches") { api.batches() })
                .put("deliveries", safeArray("deliveries") { api.deliveries() })
                .put("ready_deliveries", safeArray("ready_deliveries") { api.readyDeliveries() })
                .put("delivery_suggestions", safeArray("delivery_suggestions") { api.deliverySuggestions() })
                .put("sea_rates", safeArray("sea_rates") { api.monthlyShippingRates() })
                .put("air_rates", safeArray("air_rates") { api.monthlyAirRates() })
                .put("dashboard", safeObject("dashboard") { api.dashboard() })
                .put("profile", safeObject("profile") { api.profile() })
                .put("settings", safeObject("settings") { api.settings() })
                .put("cached_at", System.currentTimeMillis())
            NativeOfflineStore.saveSnapshot(context, snapshot)
        } catch (error: Exception) {
            retryable = true
            if (message == "Sync completed.") message = error.message ?: "Could not refresh the offline business snapshot."
        }

        NativeSyncResult(
            syncedSales = synced,
            pendingSales = NativeOfflineStore.pendingCount(context),
            conflicts = NativeOfflineStore.conflictCount(context),
            changesReceived = changesReceived,
            cursor = cursor,
            message = message,
            retryable = retryable
        )
    }
}

internal object NativeOfflineSyncScheduler {
    fun enqueue(context: Context) {
        val constraints = Constraints.Builder()
            .setRequiredNetworkType(NetworkType.CONNECTED)
            .build()
        val request = OneTimeWorkRequestBuilder<NativeOfflineSyncWorker>()
            .setConstraints(constraints)
            .setBackoffCriteria(androidx.work.BackoffPolicy.EXPONENTIAL, 30, java.util.concurrent.TimeUnit.SECONDS)
            .addTag("oma-offline-sync")
            .build()
        WorkManager.getInstance(context).enqueueUniqueWork(
            "oma-offline-sync",
            ExistingWorkPolicy.KEEP,
            request
        )
    }
}

internal class NativeOfflineSyncWorker(
    appContext: Context,
    params: WorkerParameters
) : CoroutineWorker(appContext, params) {
    override suspend fun doWork(): Result {
        if (TokenVault.read(applicationContext).isNullOrBlank()) return Result.success()
        val api = OmaApiProvider.create(applicationContext)
        if (!api.writesAllowed() && NativeOfflineStore.pendingCount(applicationContext) > 0) return Result.failure()
        return try {
            val result = NativeOfflineSync.run(applicationContext, api)
            if (result.retryable) Result.retry() else Result.success()
        } catch (_: Exception) {
            Result.retry()
        }
    }
}
