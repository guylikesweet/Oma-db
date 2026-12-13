package com.omagroup.salesapp.preview

import android.content.Context
import android.security.keystore.KeyInfo
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.security.KeyStore
import javax.crypto.SecretKey
import javax.crypto.SecretKeyFactory

@RunWith(AndroidJUnit4::class)
class TokenVaultKeystoreTest {
    private lateinit var context: Context

    @Before
    fun setUp() {
        context = ApplicationProvider.getApplicationContext()
        TokenVault.clear(context)
    }

    @After
    fun tearDown() {
        TokenVault.clear(context)
        KeyStore.getInstance("AndroidKeyStore").apply { load(null) }.deleteEntry("oma_sales_session_key")
    }

    @Test
    fun sessionAndOfflineValuesAreCiphertextBackedByAndroidKeystoreAesKey() {
        val token = "keystore-session-secret-01"
        val offlineValue = """{"owner_user_id":42,"pending":true}"""

        TokenVault.save(context, token)
        TokenVault.saveSecureValueDurable(context, "keystore_probe", offlineValue)

        val preferences = context.getSharedPreferences("oma_secure_session", Context.MODE_PRIVATE)
        val storedToken = preferences.getString("access_token", null)
        val storedOfflineValue = preferences.getString("secure_keystore_probe", null)

        assertNotNull(storedToken)
        assertNotNull(storedOfflineValue)
        assertNotEquals(token, storedToken)
        assertNotEquals(offlineValue, storedOfflineValue)
        assertEquals(token, TokenVault.read(context))
        assertEquals(offlineValue, TokenVault.readSecureValue(context, "keystore_probe"))

        val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val key = keyStore.getKey("oma_sales_session_key", null) as? SecretKey
        assertNotNull("AES key must exist in AndroidKeyStore", key)
        assertEquals("AES", key!!.algorithm)

        val keyInfo = SecretKeyFactory.getInstance(key.algorithm, "AndroidKeyStore")
            .getKeySpec(key, KeyInfo::class.java) as KeyInfo
        assertEquals(KeyProperties.ORIGIN_GENERATED, keyInfo.origin)
        assertTrue(keyInfo.keySize >= 128)
        assertTrue(keyInfo.purposes and KeyProperties.PURPOSE_ENCRYPT != 0)
        assertTrue(keyInfo.purposes and KeyProperties.PURPOSE_DECRYPT != 0)
    }

    @Test
    fun aesGcmUsesFreshIvAndRejectsCiphertextTampering() {
        val token = "randomized-keystore-ciphertext"
        TokenVault.save(context, token)
        val preferences = context.getSharedPreferences("oma_secure_session", Context.MODE_PRIVATE)
        val firstCiphertext = preferences.getString("access_token", null)

        TokenVault.save(context, token)
        val secondCiphertext = preferences.getString("access_token", null)

        assertNotNull(firstCiphertext)
        assertNotNull(secondCiphertext)
        assertNotEquals("AES-GCM must use a fresh IV for each encryption", firstCiphertext, secondCiphertext)
        assertEquals(token, TokenVault.read(context))

        val tamperedBytes = Base64.decode(requireNotNull(secondCiphertext), Base64.NO_WRAP)
        tamperedBytes[tamperedBytes.lastIndex] = (tamperedBytes.last().toInt() xor 0x01).toByte()
        val tamperedCiphertext = Base64.encodeToString(tamperedBytes, Base64.NO_WRAP)
        preferences.edit().putString("access_token", tamperedCiphertext).commit()
        assertNull("Modified ciphertext must fail GCM authentication", TokenVault.read(context))
    }

    // Recreating Context is a durability check, not a process-death test.
    // The real process-stop/relaunch verification remains in final device acceptance.
    @Test
    fun committedEncryptedSessionAndOfflineValuesCanBeReadThroughRecreatedContext() {
        val token = "durable-session-secret-02"
        val offlineValue = """{"owner_user_id":43,"cursor":918}"""

        TokenVault.save(context, token)
        TokenVault.saveSecureValueDurable(context, "restart_probe", offlineValue)

        val freshContext = context.createPackageContext(context.packageName, 0)
        assertEquals(token, TokenVault.read(freshContext))
        assertEquals(offlineValue, TokenVault.readSecureValue(freshContext, "restart_probe"))
    }
}
