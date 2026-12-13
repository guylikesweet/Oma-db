package com.omagroup.salesapp.preview

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import java.net.URI
import org.json.JSONObject
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

internal interface SecureValueTestAdapter {
    fun put(key: String, value: String)
    fun get(key: String): String?
    fun remove(key: String)
    fun clear()
}

internal object TokenVault {
    @Volatile
    internal var secureValueTestAdapter: SecureValueTestAdapter? = null
    private const val PREFS = "oma_secure_session"
    private const val TOKEN = "access_token"
    private const val BIOMETRIC = "biometric_credential"
    private const val BIOMETRIC_USERNAME = "biometric_username"
    private const val BIOMETRIC_ENABLED = "biometric_enabled"
    private const val KEY_ALIAS = "oma_sales_session_key"

    private fun key(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(KEY_ALIAS, null) as? SecretKey)?.let { return it }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(KeyGenParameterSpec.Builder(
            KEY_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
        ).setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setRandomizedEncryptionRequired(true)
            .build())
        return generator.generateKey()
    }

    private fun encrypt(value: String): String {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key())
        return Base64.encodeToString(cipher.iv + cipher.doFinal(value.toByteArray(Charsets.UTF_8)), Base64.NO_WRAP)
    }

    private fun decrypt(value: String?): String? = runCatching {
        val packed = Base64.decode(value, Base64.NO_WRAP)
        require(packed.size > 12)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, packed.copyOfRange(0, 12)))
        String(cipher.doFinal(packed.copyOfRange(12, packed.size)), Charsets.UTF_8)
    }.getOrNull()

    fun save(context: Context, token: String, biometricCredential: String? = null, username: String? = null) {
        val previousUsername = readBiometricUsername(context)
        val editor = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putString(TOKEN, encrypt(token))
        if (!biometricCredential.isNullOrBlank()) {
            editor.putString(BIOMETRIC, encrypt(biometricCredential))
            if (!username.isNullOrBlank()) {
                editor.putString(BIOMETRIC_USERNAME, encrypt(username))
                if (previousUsername != username) editor.putBoolean(BIOMETRIC_ENABLED, false)
            }
        } else {
            editor.remove(BIOMETRIC)
            editor.remove(BIOMETRIC_USERNAME)
            editor.putBoolean(BIOMETRIC_ENABLED, false)
        }
        check(editor.commit()) { "Could not persist encrypted session credentials." }
    }

    fun updateToken(context: Context, token: String) {
        check(context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putString(TOKEN, encrypt(token)).commit()) { "Could not persist encrypted session token." }
    }

    fun updateBiometricUsername(context: Context, username: String) {
        if (!readBiometricCredential(context).isNullOrBlank()) {
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
                .putString(BIOMETRIC_USERNAME, encrypt(username)).apply()
        }
    }

    fun read(context: Context): String? =
        decrypt(context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(TOKEN, null))

    fun readBiometricCredential(context: Context): String? =
        decrypt(context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(BIOMETRIC, null))

    fun readBiometricUsername(context: Context): String? =
        decrypt(context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(BIOMETRIC_USERNAME, null))

    fun biometricEnabled(context: Context): Boolean =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getBoolean(BIOMETRIC_ENABLED, false)

    fun setBiometricEnabled(context: Context, enabled: Boolean) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putBoolean(BIOMETRIC_ENABLED, enabled).apply()
    }

    fun clearSession(context: Context) {
        check(context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().remove(TOKEN).commit()) {
            "Could not clear the local session token."
        }
    }

    fun saveSecureValue(context: Context, key: String, value: String) {
        secureValueTestAdapter?.let { it.put(key, value); return }
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putString("secure_$key", encrypt(value)).apply()
    }

    fun saveSecureValueDurable(context: Context, key: String, value: String) {
        secureValueTestAdapter?.let { it.put(key, value); return }
        check(context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putString("secure_$key", encrypt(value)).commit()) { "Could not persist encrypted offline data." }
    }

    fun readSecureValue(context: Context, key: String): String? {
        secureValueTestAdapter?.let { return it.get(key) }
        return decrypt(context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString("secure_$key", null))
    }

    fun removeSecureValue(context: Context, key: String) {
        secureValueTestAdapter?.let { it.remove(key); return }
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().remove("secure_$key").apply()
    }

    fun clear(context: Context) {
        secureValueTestAdapter?.let { it.clear(); return }
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().clear().apply()
    }
}

internal object OmaApiProvider {
    // Process-local injection point used by instrumentation tests. Production
    // launches always use the build-configured API URL unless a test installs
    // an in-process factory before MainActivity is created.
    @Volatile
    var testFactory: ((Context) -> OmaApi)? = null

    fun create(context: Context): OmaApi = testFactory?.invoke(context) ?: OmaApi(context)
}

internal class OmaApi(
    private val context: Context,
    private val baseUrl: String = BuildConfig.OMA_API_BASE_URL,
    private val tokenProvider: () -> String? = { TokenVault.read(context) },
    private val sessionWriter: (String, String?, String?) -> Unit = { token, biometric, username -> TokenVault.save(context, token, biometric, username) },
    private val sessionClearer: () -> Unit = { TokenVault.clearSession(context) },
) {
    companion object {
        const val PRODUCTION_API_BASE_URL = "https://oma-db.onrender.com/api"
    }


    private val client = okhttp3.OkHttpClient.Builder()
        .connectTimeout(20, java.util.concurrent.TimeUnit.SECONDS)
        .readTimeout(30, java.util.concurrent.TimeUnit.SECONDS)
        .writeTimeout(30, java.util.concurrent.TimeUnit.SECONDS)
        .build()
    // Receipt rendering can wake the free production service from sleep.
    // Keep the longer wait isolated to binary receipt downloads only.
    private val receiptDownloadClient = client.newBuilder()
        .readTimeout(90, java.util.concurrent.TimeUnit.SECONDS)
        .callTimeout(95, java.util.concurrent.TimeUnit.SECONDS)
        .build()
    private val jsonType = "application/json; charset=utf-8".toMediaType()

    private fun buildRequest(
        path: String,
        method: String,
        body: JSONObject?,
        auth: Boolean,
        accept: String = "application/json"
    ): okhttp3.Request {
        val builder = okhttp3.Request.Builder()
            .url(baseUrl + path)
            .header("Accept", accept)
        if(auth) tokenProvider()?.let { builder.header("Authorization", "Bearer $it") }
        val requestBody = body?.toString()?.toRequestBody(jsonType)
        when(method.uppercase()) {
            "GET" -> builder.get()
            "POST" -> builder.post(requestBody ?: "{}".toRequestBody(jsonType))
            "PUT" -> builder.put(requestBody ?: "{}".toRequestBody(jsonType))
            "PATCH" -> builder.patch(requestBody ?: "{}".toRequestBody(jsonType))
            "DELETE" -> builder.delete(requestBody)
            else -> builder.method(method.uppercase(), requestBody)
        }
        return builder.build()
    }

    fun writesAllowed(): Boolean {
        val uri = runCatching { URI(baseUrl) }.getOrNull() ?: return false
        if(uri.scheme !in setOf("http", "https") || uri.host.isNullOrBlank()) return false
        val isProductionHost = uri.host.equals("oma-db.onrender.com", ignoreCase = true)
        val isProductionApiPath = uri.path.trimEnd('/').equals("/api", ignoreCase = true)
        return !(isProductionHost && isProductionApiPath) || BuildConfig.OMA_ALLOW_PRODUCTION_WRITES
    }

    private fun write(path: String, method: String, body: JSONObject): JSONObject {
        if(!writesAllowed()) {
            throw ApiException("This preview is connected to production in read-only mode. Configure an approved API base URL before testing changes.", 403)
        }
        return request(path, method, body)
    }

    private fun request(path: String, method: String = "GET", body: JSONObject? = null, auth: Boolean = true): JSONObject {
        client.newCall(buildRequest(path, method, body, auth)).execute().use { response ->
            val raw = response.body?.string().orEmpty()
            val parsed = runCatching { JSONObject(raw) }.getOrElse { JSONObject().put("message", raw) }
            if(!response.isSuccessful) {
                if(response.code == 401) sessionClearer()
                throw ApiException(parsed.optString("error").ifBlank {
                    parsed.optString("message").ifBlank { "Request failed (${response.code})." }
                }, response.code)
            }
            return parsed
        }
    }

    private fun requestArray(path: String): JSONArray {
        client.newCall(buildRequest(path, "GET", null, true)).execute().use { response ->
            val raw = response.body?.string().orEmpty()
            if(!response.isSuccessful) {
                val message = runCatching { JSONObject(raw).optString("error") }.getOrNull().orEmpty()
                if(response.code == 401) sessionClearer()
                throw ApiException(message.ifBlank { "Request failed (${response.code})." }, response.code)
            }
            return JSONArray(raw)
        }
    }

    private fun requestBytes(path: String): ByteArray? {
        client.newCall(buildRequest(path, "GET", null, true)).execute().use { response ->
            if(response.code == 401) sessionClearer()
            if(!response.isSuccessful) return null
            return response.body?.bytes()
        }
    }

    private fun downloadBytes(path: String, receiptTimeout: Boolean = false): ByteArray {
        val downloadClient = if (receiptTimeout) receiptDownloadClient else client
        downloadClient.newCall(
            buildRequest(path, "GET", null, true, "application/pdf, image/png, image/jpeg, */*")
        ).execute().use { response ->
            val bytes = response.body?.bytes() ?: ByteArray(0)
            if(!response.isSuccessful) {
                if(response.code == 401) sessionClearer()
                val raw = String(bytes, Charsets.UTF_8)
                val parsed = runCatching { JSONObject(raw) }.getOrElse { JSONObject().put("message", raw) }
                throw ApiException(parsed.optString("error").ifBlank {
                    parsed.optString("message").ifBlank { "Download failed (${response.code})." }
                }, response.code)
            }
            if(bytes.isEmpty()) throw ApiException("The server returned an empty file.", 502)
            return bytes
        }
    }

    fun hasSession(): Boolean = !tokenProvider().isNullOrBlank()

    fun login(username: String, password: String): JSONObject =
        request("/v1/auth/login", "POST", JSONObject().put("username", username).put("password", password), false)
            .also { sessionWriter(it.getString("token"), it.optString("biometric_credential").ifBlank { null }, it.optJSONObject("user")?.optString("username")) }

    fun biometricUsername() = TokenVault.readBiometricUsername(context)
    fun hasBiometricCredential() = TokenVault.biometricEnabled(context) && hasBiometricMaterial()
    fun hasBiometricMaterial() = !TokenVault.readBiometricCredential(context).isNullOrBlank() && !biometricUsername().isNullOrBlank()
    fun setBiometricEnabled(enabled: Boolean) = TokenVault.setBiometricEnabled(context, enabled)
    fun biometricLogin(): JSONObject {
        val username = biometricUsername() ?: throw ApiException("Sign in with your password first.", 401)
        val credential = TokenVault.readBiometricCredential(context) ?: throw ApiException("Biometric sign-in is not set up.", 401)
        return request("/v1/auth/biometric-login", "POST", JSONObject().put("username", username).put("credential", credential), false)
            .also { TokenVault.updateToken(context, it.getString("token")) }
    }

    fun me() = request("/v1/auth/me")
    fun dashboard() = request("/v1/dashboard")
    fun products() = requestArray("/v1/products")
    fun sales(limit: Int = 100, offset: Int = 0, query: String = ""): JSONArray {
        val encodedQuery = java.net.URLEncoder.encode(query, Charsets.UTF_8.name())
        val suffix = if (query.isBlank()) "" else "&q=$encodedQuery"
        return requestArray("/v1/sales?limit=${limit.coerceIn(1, 500)}&offset=${offset.coerceAtLeast(0)}$suffix")
    }

    // Operational screens must not silently omit older eligible preorder sales.
    // Fetch bounded pages until the server returns a short page.
    fun allSales(pageSize: Int = 500): JSONArray {
        val size = pageSize.coerceIn(1, 500)
        val result = JSONArray()
        var offset = 0
        while (true) {
            val page = sales(size, offset)
            for (index in 0 until page.length()) result.put(page.opt(index))
            offset += page.length()
            if (page.length() < size) break
        }
        return result
    }
    fun users() = requestArray("/v1/users")
    fun settings() = request("/v1/settings")
    fun profile() = request("/v1/profile")
    fun updateProfile(username: String, photoBase64: String? = null) = write("/v1/profile", "PATCH", JSONObject().put("username", username).apply {
        if(photoBase64 != null) put("profile_photo_base64", photoBase64)
    })
    fun userAvatar(id: Int): ByteArray? = requestBytes("/v1/users/$id/avatar")
    fun reportSales(startDate: String = "", endDate: String = "") = request("/v1/reports/sales" + if(startDate.isNotBlank() && endDate.isNotBlank()) "?start_date=$startDate&end_date=$endDate" else "")
    fun reportShipping() = requestArray("/v1/reports/shipping")
    fun reportInventory() = requestArray("/v1/reports/inventory")
    fun stockLog() = requestArray("/v1/stock-log")
    fun auditLog() = requestArray("/v1/audit?limit=100")
    fun notificationDiagnostic() = request("/v1/notifications/diagnostic")
    fun clearTestData(confirmation: String) = write("/v1/admin/clear-test-data", "POST", JSONObject().put("confirmation", confirmation))
    fun courierRates() = requestArray("/v1/courier-rates")
    fun createCourierRate(state: String, ratePerCbm: String, operationId: String) = write("/v1/courier-rates", "POST", JSONObject().put("state", state).put("rate_per_cbm", ratePerCbm).put("operation_id", operationId))
    fun updateCourierRate(id: Int, state: String, ratePerCbm: String, operationId: String) = write("/v1/courier-rates/$id", "PUT", JSONObject().put("state", state).put("rate_per_cbm", ratePerCbm).put("operation_id", operationId))
    fun deleteCourierRate(id: Int, operationId: String) = write("/v1/courier-rates/$id", "DELETE", JSONObject().put("operation_id", operationId))
    fun anniePrivateMessages() = requestArray("/v1/annie/private-chat")
    fun sendAnniePrivateMessage(content: String) = request("/v1/annie/private-chat", "POST", JSONObject().put("content", content))
    fun sendAnnieMemoToTeam(content: String) = request("/v1/annie/private-chat/send-to-team", "POST", JSONObject().put("content", content))
    // Device-token registration is an authenticated account setting, not a business mutation.
    // It remains permitted in production preview mode so opted-in staff can receive alerts.
    fun registerPushDevice(
        token: String,
        platform: String = "android",
        channelVersion: String = "native-1",
        previousToken: String? = null,
    ) = request("/v1/notifications/register-device", "POST", JSONObject()
        .put("token", token)
        .put("platform", platform)
        .put("notification_channel_version", channelVersion)
        .apply { if (!previousToken.isNullOrBlank() && previousToken != token) put("previous_token", previousToken) })
    fun unregisterPushDevice(token: String) =
        request("/v1/notifications/unregister-device", "POST", JSONObject().put("token", token))
    fun syncChanges(cursor: Long, limit: Int = 500) =
        request("/v1/sync?cursor=$cursor&limit=${limit.coerceIn(1, 1000)}")
    fun saleDetail(id: Int) = request("/v1/sales/$id")

    fun saleReceiptPdf(id: Int): ByteArray = downloadBytes("/v1/sales/$id/receipt.pdf", receiptTimeout = true)
    fun saleReceiptImage(id: Int, format: String): ByteArray {
        require(format == "png" || format == "jpg") { "Unsupported receipt image format." }
        return downloadBytes("/v1/sales/$id/receipt.$format", receiptTimeout = true)
    }
    fun paymentReceiptPng(saleId: Int, paymentId: Int): ByteArray =
        downloadBytes("/v1/sales/$saleId/payments/$paymentId/receipt.png", receiptTimeout = true)

    fun batches() = requestArray("/v1/batches")
    fun batchDetail(id: Int) = request("/v1/batches/$id")
    fun createBatch(
        name: String, transportMode: String, notes: String,
        saleIds: List<Int>, sharedSpaceDiscounts: JSONObject, operationId: String
    ): JSONObject = write("/v1/batches", "POST", JSONObject()
        .put("operation_id", operationId)
        .put("name", name.trim())
        .put("transport_mode", transportMode)
        .put("notes", notes.trim())
        .put("sale_ids", JSONArray().apply { saleIds.forEach { put(it) } })
        .put("shared_space_discounts", sharedSpaceDiscounts))

    fun arriveBatch(id: Int, operationId: String) =
        write("/v1/batches/$id/arrive", "POST", JSONObject().put("operation_id", operationId))

    fun undoBatchArrival(id: Int, operationId: String) =
        write("/v1/batches/$id/undo-arrival", "POST", JSONObject().put("operation_id", operationId))

    fun batchPaymentReminders(id: Int) = requestArray("/v1/batches/$id/payment-reminders")
    fun batchArrivalNotices(id: Int) = requestArray("/v1/batches/$id/arrival-notices")
    fun monthlyShippingRates() = requestArray("/v1/monthly-shipping-rates")
    fun monthlyAirRates() = requestArray("/v1/monthly-air-rates")

    fun createMonthlyShippingRate(ratePerCbm: String, operationId: String) =
        write("/v1/monthly-shipping-rates", "POST", JSONObject()
            .put("operation_id", operationId).put("rate_per_cbm", ratePerCbm.trim()))

    fun createMonthlyAirRate(rateType: String, ratePerKg: String, operationId: String) =
        write("/v1/monthly-air-rates", "POST", JSONObject()
            .put("operation_id", operationId).put("rate_type", rateType)
            .put("rate_per_kg", ratePerKg.trim()))

    fun settleShipping(saleId: Int, operationId: String) =
        write("/v1/sales/$saleId/settle-shipping", "POST", JSONObject().put("operation_id", operationId))

    fun deliveries() = requestArray("/v1/deliveries")
    fun readyDeliveries() = requestArray("/v1/deliveries/ready")
    fun deliverySuggestions() = requestArray("/v1/deliveries/suggestions")

    fun createDelivery(
        saleIds: List<Int>, method: String, address: String, notes: String,
        courierName: String, courierPhone: String, operationId: String
    ): JSONObject = write("/v1/deliveries", "POST", JSONObject()
        .put("operation_id", operationId)
        .put("sale_ids", JSONArray().apply { saleIds.forEach { put(it) } })
        .put("method", method)
        .put("delivery_address", address.trim())
        .put("notes", notes.trim())
        .put("courier_name", courierName.trim())
        .put("courier_phone", courierPhone.trim()))

    fun updateDeliveryStatus(
        deliveryId: Int, status: String, operationId: String,
        courierName: String, courierPhone: String, recipientName: String,
        proofReference: String, failureReason: String, historyNote: String
    ): JSONObject = write("/v1/deliveries/$deliveryId/status", "POST", JSONObject()
        .put("operation_id", operationId)
        .put("status", status)
        .put("courier_name", courierName.trim())
        .put("courier_phone", courierPhone.trim())
        .put("recipient_name", recipientName.trim())
        .put("proof_reference", proofReference.trim())
        .put("failure_reason", failureReason.trim())
        .put("history_note", historyNote.trim()))

    fun prepareDeliveryLabel(
        deliveryId: Int, weightKg: String, dimensions: String, remarks: String, operationId: String
    ): JSONObject = write("/v1/deliveries/$deliveryId/label", "POST", JSONObject()
        .put("operation_id", operationId)
        .put("package_weight_kg", weightKg.trim())
        .put("package_dimensions", dimensions.trim())
        .put("remarks", remarks.trim()))

    fun deliveryLabelPdf(deliveryId: Int): ByteArray =
        downloadBytes("/v1/deliveries/$deliveryId/label.pdf")

    fun chatMessages(limit: Int = 100, beforeId: Int? = null): JSONArray {
        val safeLimit = limit.coerceIn(1, 200)
        val cursor = beforeId?.let { "&before_id=$it" }.orEmpty()
        return requestArray("/v1/chat/messages?limit=$safeLimit$cursor")
    }

    fun sendChatMessage(
        message: String,
        clientOperationId: String,
        localAnnie: Boolean = false,
        replyToId: Int? = null,
        attachmentBase64: String? = null,
        attachmentFilename: String? = null,
        audioBase64: String? = null,
        audioFilename: String? = null,
        audioMimeType: String? = null
    ): JSONObject {
        val body = JSONObject()
            .put("content", message.trim())
            .put("client_operation_id", clientOperationId)
            .put("local_annie", localAnnie)
        if (replyToId != null) body.put("reply_to_id", replyToId)
        if (!attachmentBase64.isNullOrBlank()) body.put("attachment_base64", attachmentBase64)
        if (!attachmentFilename.isNullOrBlank()) body.put("attachment_filename", attachmentFilename)
        if (!audioBase64.isNullOrBlank()) body.put("audio_base64", audioBase64)
        if (!audioFilename.isNullOrBlank()) body.put("audio_filename", audioFilename)
        if (!audioMimeType.isNullOrBlank()) body.put("audio_mimetype", audioMimeType)
        return write("/v1/chat/messages", "POST", body)
    }

    fun updateChatMessage(messageId: Int, content: String): JSONObject =
        write("/v1/chat/messages/$messageId", "PATCH", JSONObject().put("content", content.trim()))

    fun deleteChatMessage(messageId: Int): JSONObject =
        write("/v1/chat/messages/$messageId", "DELETE", JSONObject())

    fun reactChatMessage(messageId: Int, emoji: String, add: Boolean = true): JSONObject =
        write("/v1/chat/messages/$messageId/react", if (add) "POST" else "DELETE", JSONObject().put("emoji", emoji))

    fun chatAttachmentBytes(messageId: Int): ByteArray =
        downloadBytes("/v1/chat/messages/$messageId/attachment")

    fun chatAudioBytes(messageId: Int): ByteArray =
        downloadBytes("/v1/chat/messages/$messageId/audio")

    fun annieBusinessContext(question: String): JSONObject =
        request("/v1/annie/context", "POST", JSONObject().put("question", question.trim()))

    fun fallbackAnnieAnswer(questionMessageId: Int): JSONObject =
        write("/v1/annie/fallback", "POST", JSONObject().put("question_message_id", questionMessageId))

    fun saveLocalAnnieReply(questionMessageId: Int, content: String): JSONObject =
        write("/v1/annie/local-reply", "POST", JSONObject()
            .put("question_message_id", questionMessageId)
            .put("content", content.trim()))
    fun salePayments(id: Int) = request("/v1/sales/$id/payments")
    fun recordSalePayment(id: Int, amount: String, reference: String, sessionId: String, notes: String = ""): JSONObject =
        write("/v1/sales/$id/payments", "POST", JSONObject()
            .put("amount", amount.trim())
            .put("transaction_reference", reference.trim())
            .put("session_id", if (sessionId.isBlank()) JSONObject.NULL else sessionId.trim())
            .put("notes", notes.trim())
            .put("verification_confirmed", true))

    fun voidSalePayment(saleId: Int, paymentId: Int, reason: String): JSONObject =
        write("/v1/sales/$saleId/payments/$paymentId/void", "POST", JSONObject().put("reason", reason.trim()))
    fun saleJourney(id: Int) = request("/v1/sales/$id/journey")
    fun updateJourneyStage(id: Int, stage: String) = write("/v1/sales/journey", "POST", JSONObject()
        .put("operation_id", java.util.UUID.randomUUID().toString()).put("sale_ids", JSONArray().put(id)).put("stage", stage))
    fun updateSaleStatus(id: Int, status: String) = write("/v1/sales/$id/status", "POST", JSONObject().put("operation_id", java.util.UUID.randomUUID().toString()).put("status", status))
    fun changePassword(current: String, next: String) = write("/v1/auth/change-password", "POST", JSONObject().put("current_password", current).put("new_password", next)).also { sessionWriter(it.getString("token"), null, null) }
    fun changeUsername(next: String) = write("/v1/auth/change-username", "POST", JSONObject().put("new_username", next)).also { TokenVault.updateBiometricUsername(context, it.optString("username")) }
    fun updateSettings(values: JSONObject) = write("/v1/settings", "PUT", values.put("operation_id", java.util.UUID.randomUUID().toString()))
    fun updateUser(id: Int, values: JSONObject) = write("/v1/users/$id", "PATCH", values.put("operation_id", java.util.UUID.randomUUID().toString()))
    fun costCalculator(values: JSONObject) = request("/v1/products/cost-calculator", "POST", values)

    fun deleteProductImage(id: Int) = write("/v1/products/$id/image", "DELETE", JSONObject())
    fun productImage(id: Int): ByteArray? = requestBytes("/v1/products/$id/image")
    fun uploadProductImage(id: Int, imageBase64: String, mimeType: String, filename: String): JSONObject =
        write("/v1/products/$id/image", "POST", JSONObject()
            .put("image_base64", imageBase64).put("mimetype", mimeType).put("filename", filename))

    fun deleteProduct(id: Int) = write("/v1/products/$id", "DELETE", JSONObject().put("operation_id", java.util.UUID.randomUUID().toString()))
    fun updateProduct(id: Int, values: JSONObject): JSONObject =
        write("/v1/products/$id", "PATCH", values.put("operation_id", java.util.UUID.randomUUID().toString()))
    fun createProduct(values: JSONObject): JSONObject =
        write("/v1/products", "POST", values.put("operation_id", java.util.UUID.randomUUID().toString()))

    fun adjustStock(productId: Int, change: Int, reason: String): JSONObject =
        write("/v1/stock/adjust", "POST", JSONObject()
            .put("operation_id", java.util.UUID.randomUUID().toString())
            .put("product_id", productId).put("change_qty", change).put("reason", reason))

    fun createSalePayload(
        customer: String, phone: String, address: String, city: String, state: String, notes: String,
        items: JSONArray, paymentStatus: String, saleType: String,
        operationId: String = java.util.UUID.randomUUID().toString()
    ): JSONObject = JSONObject()
        .put("operation_id", operationId)
        .put("customer_name", customer).put("customer_phone", phone)
        .put("customer_address", address).put("customer_city", city).put("customer_state", state)
        .put("notes", notes).put("payment_status", paymentStatus).put("sale_type", saleType)
        .put("items", JSONArray(items.toString()))

    fun submitSalePayload(payload: JSONObject): JSONObject =
        write("/v1/sales", "POST", JSONObject(payload.toString()))

    fun replayQueuedSale(payload: JSONObject): JSONObject =
        write("/v1/sales", "POST", JSONObject(payload.toString()).put("offline_origin", true))

    fun createSale(
        customer: String, phone: String, address: String, city: String, state: String, notes: String,
        items: JSONArray, paymentStatus: String, saleType: String,
        operationId: String = java.util.UUID.randomUUID().toString()
    ): JSONObject = submitSalePayload(createSalePayload(
        customer, phone, address, city, state, notes, items, paymentStatus, saleType, operationId
    ))

    fun createUser(username: String, password: String, role: String): JSONObject =
        write("/v1/users", "POST", JSONObject()
            .put("operation_id", java.util.UUID.randomUUID().toString())
            .put("username", username).put("password", password).put("role", role))

    fun logout() {
        val pushToken = TokenVault.readSecureValue(context, "push_fcm_token")
        if (!pushToken.isNullOrBlank()) {
            runCatching { unregisterPushDevice(pushToken) }
        }
        runCatching { request("/v1/auth/logout", "POST", JSONObject()) }
        TokenVault.saveSecureValueDurable(context, "push_fcm_token", "")
        sessionClearer()
    }
}

internal class ApiException(message: String, val statusCode: Int) : Exception(message)
