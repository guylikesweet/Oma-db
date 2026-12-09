package com.omagroup.salesapp.preview

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import com.omagroup.salesapp.shared.OmaSalesEnvironment
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

internal object TokenVault {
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
        editor.apply()
    }

    fun updateToken(context: Context, token: String) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString(TOKEN, encrypt(token)).apply()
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
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().remove(TOKEN).apply()
    }

    fun clear(context: Context) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().clear().apply()
    }
}

internal class OmaApi(private val context: Context, private val baseUrl: String = BASE_URL) {
    companion object { const val BASE_URL = OmaSalesEnvironment.API_BASE_URL }

    private fun request(path: String, method: String = "GET", body: JSONObject? = null, auth: Boolean = true): JSONObject {
        val connection = (URL(baseUrl + path).openConnection() as HttpURLConnection).apply {
            requestMethod = method
            connectTimeout = 20_000
            readTimeout = 30_000
            setRequestProperty("Accept", "application/json")
            if (auth) TokenVault.read(context)?.let { setRequestProperty("Authorization", "Bearer $it") }
            if (body != null) {
                doOutput = true
                setRequestProperty("Content-Type", "application/json; charset=utf-8")
            }
        }
        try {
            if (body != null) connection.outputStream.use { it.write(body.toString().toByteArray(Charsets.UTF_8)) }
            val code = connection.responseCode
            val stream = if (code in 200..299) connection.inputStream else connection.errorStream
            val raw = stream?.bufferedReader()?.use { it.readText() }.orEmpty()
            val parsed = runCatching { JSONObject(raw) }.getOrElse { JSONObject().put("message", raw) }
            if (code !in 200..299) {
                if (code == 401) TokenVault.clearSession(context)
                throw ApiException(parsed.optString("error").ifBlank {
                    parsed.optString("message").ifBlank { "Request failed ($code)." }
                }, code)
            }
            return parsed
        } finally { connection.disconnect() }
    }

    fun hasSession(): Boolean = !TokenVault.read(context).isNullOrBlank()

    fun login(username: String, password: String): JSONObject =
        request("/v1/auth/login", "POST", JSONObject().put("username", username).put("password", password), false)
            .also { TokenVault.save(context, it.getString("token"), it.optString("biometric_credential").ifBlank { null }, it.optJSONObject("user")?.optString("username")) }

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
    fun sales() = requestArray("/v1/sales?limit=100")
    fun users() = requestArray("/v1/users")
    fun settings() = request("/v1/settings")
    fun profile() = request("/v1/profile")
    fun updateProfile(username: String, photoBase64: String? = null) = request("/v1/profile", "PATCH", JSONObject().put("username", username).apply {
        if(photoBase64 != null) put("profile_photo_base64", photoBase64)
    })
    fun userAvatar(id: Int): ByteArray? {
        val connection = (URL("$baseUrl/v1/users/$id/avatar").openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"; connectTimeout = 15_000; readTimeout = 20_000
            TokenVault.read(context)?.let { setRequestProperty("Authorization", "Bearer $it") }
        }
        try {
            if(connection.responseCode !in 200..299) return null
            return connection.inputStream.use { it.readBytes() }
        } finally { connection.disconnect() }
    }
    fun reportSales(startDate: String = "", endDate: String = "") = request("/v1/reports/sales" + if(startDate.isNotBlank() && endDate.isNotBlank()) "?start_date=$startDate&end_date=$endDate" else "")
    fun reportShipping() = requestArray("/v1/reports/shipping")
    fun reportInventory() = requestArray("/v1/reports/inventory")
    fun stockLog() = requestArray("/v1/stock-log")
    fun auditLog() = requestArray("/v1/audit?limit=100")
    fun notificationDiagnostic() = request("/v1/notifications/diagnostic")
    fun saleDetail(id: Int) = request("/v1/sales/$id")
    fun saleJourney(id: Int) = request("/v1/sales/$id/journey")
    fun updateJourneyStage(id: Int, stage: String) = request("/v1/sales/journey", "POST", JSONObject()
        .put("operation_id", java.util.UUID.randomUUID().toString()).put("sale_ids", JSONArray().put(id)).put("stage", stage))
    fun updateSaleStatus(id: Int, status: String) = request("/v1/sales/$id/status", "POST", JSONObject().put("operation_id", java.util.UUID.randomUUID().toString()).put("status", status))
    fun changePassword(current: String, next: String) = request("/v1/auth/change-password", "POST", JSONObject().put("current_password", current).put("new_password", next)).also { TokenVault.save(context, it.getString("token")) }
    fun changeUsername(next: String) = request("/v1/auth/change-username", "POST", JSONObject().put("new_username", next)).also { TokenVault.updateBiometricUsername(context, it.optString("username")) }
    fun updateSettings(values: JSONObject) = request("/v1/settings", "PUT", values.put("operation_id", java.util.UUID.randomUUID().toString()))
    fun updateUser(id: Int, values: JSONObject) = request("/v1/users/$id", "PATCH", values.put("operation_id", java.util.UUID.randomUUID().toString()))
    fun costCalculator(values: JSONObject) = request("/v1/products/cost-calculator", "POST", values)

    fun deleteProductImage(id: Int) = request("/v1/products/$id/image", "DELETE")
    fun productImage(id: Int): ByteArray? {
        val connection = (URL("$baseUrl/v1/products/$id/image").openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"; connectTimeout = 15_000; readTimeout = 20_000
            TokenVault.read(context)?.let { setRequestProperty("Authorization", "Bearer $it") }
        }
        try {
            if(connection.responseCode !in 200..299) return null
            return connection.inputStream.use { it.readBytes() }
        } finally { connection.disconnect() }
    }

    fun uploadProductImage(id: Int, imageBase64: String, mimeType: String, filename: String): JSONObject =
        request("/v1/products/$id/image", "POST", JSONObject()
            .put("image_base64", imageBase64).put("mimetype", mimeType).put("filename", filename))

    fun deleteProduct(id: Int) = request("/v1/products/$id", "DELETE", JSONObject().put("operation_id", java.util.UUID.randomUUID().toString()))

    fun updateProduct(id: Int, values: JSONObject): JSONObject =
        request("/v1/products/$id", "PATCH", values.put("operation_id", java.util.UUID.randomUUID().toString()))

    fun createProduct(values: JSONObject): JSONObject =
        request("/v1/products", "POST", values.put("operation_id", java.util.UUID.randomUUID().toString()))

    fun adjustStock(productId: Int, change: Int, reason: String): JSONObject =
        request("/v1/stock/adjust", "POST", JSONObject()
            .put("operation_id", java.util.UUID.randomUUID().toString())
            .put("product_id", productId).put("change_qty", change).put("reason", reason))

    fun createSale(
        customer: String, phone: String, address: String, city: String, state: String, notes: String,
        items: JSONArray, paymentStatus: String, saleType: String
    ): JSONObject = request("/v1/sales", "POST", JSONObject()
        .put("operation_id", java.util.UUID.randomUUID().toString())
        .put("customer_name", customer).put("customer_phone", phone)
        .put("customer_address", address).put("customer_city", city).put("customer_state", state)
        .put("notes", notes).put("payment_status", paymentStatus).put("sale_type", saleType)
        .put("items", items))

    fun createUser(username: String, password: String, role: String): JSONObject =
        request("/v1/users", "POST", JSONObject()
            .put("operation_id", java.util.UUID.randomUUID().toString())
            .put("username", username).put("password", password).put("role", role))

    fun logout() {
        runCatching { request("/v1/auth/logout", "POST", JSONObject()) }
        TokenVault.clearSession(context)
    }

    private fun requestArray(path: String): JSONArray {
        // Reuse the same authenticated transport while preserving top-level array responses.
        val connection = (URL(BASE_URL + path).openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"; connectTimeout = 20_000; readTimeout = 30_000
            setRequestProperty("Accept", "application/json")
            TokenVault.read(context)?.let { setRequestProperty("Authorization", "Bearer $it") }
        }
        try {
            val code = connection.responseCode
            val stream = if (code in 200..299) connection.inputStream else connection.errorStream
            val raw = stream?.bufferedReader()?.use { it.readText() }.orEmpty()
            if (code !in 200..299) {
                val message = runCatching { JSONObject(raw).optString("error") }.getOrNull().orEmpty()
                if (code == 401) TokenVault.clearSession(context)
                throw ApiException(message.ifBlank { "Request failed ($code)." }, code)
            }
            return JSONArray(raw)
        } finally { connection.disconnect() }
    }
}

internal class ApiException(message: String, val statusCode: Int) : Exception(message)
