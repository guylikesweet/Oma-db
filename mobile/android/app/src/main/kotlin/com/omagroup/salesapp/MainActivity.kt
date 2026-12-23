package com.omagroup.salesapp

import android.content.Intent
import android.net.Uri
import androidx.core.content.FileProvider
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import android.app.NotificationChannel
import android.app.NotificationManager
import android.media.AudioAttributes
import android.os.Build
import android.util.Log
import io.flutter.embedding.android.FlutterFragmentActivity

class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.omagroup.salesapp/whatsapp")
            .setMethodCallHandler { call, result ->
                if (call.method != "sendImageToWhatsApp") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                try {
                    var phone = (call.argument<String>("phone") ?: "").filter { it.isDigit() }
                    if (phone.length == 11 && phone.startsWith("0")) phone = "234" + phone.drop(1)
                    else if (phone.length == 10) phone = "234" + phone
                    val message = call.argument<String>("message") ?: ""
                    val bytes = call.argument<ByteArray>("image")
                    if (phone.length !in 10..15 || bytes == null || bytes.isEmpty()) {
                        result.error("INVALID_ARGUMENT", "A valid customer number and parcel collage are required.", null)
                        return@setMethodCallHandler
                    }
                    val file = File(cacheDir, "oma_delivery_${System.currentTimeMillis()}.jpg")
                    FileOutputStream(file).use { it.write(bytes) }
                    val uri: Uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
                    val intent = Intent(Intent.ACTION_SEND).apply {
                        type = "image/jpeg"
                        putExtra(Intent.EXTRA_STREAM, uri)
                        putExtra(Intent.EXTRA_TEXT, message)
                        putExtra("jid", "$phone@s.whatsapp.net")
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    }

                    // OmaSales customer messaging should consistently prefer
                    // WhatsApp Business, matching the other customer-message
                    // actions in the app. Use personal WhatsApp only when
                    // WhatsApp Business is not installed or cannot handle it.
                    try {
                        intent.setPackage("com.whatsapp.w4b")
                        startActivity(intent)
                        result.success(true)
                    } catch (businessUnavailable: Exception) {
                        try {
                            intent.setPackage("com.whatsapp")
                            startActivity(intent)
                            result.success(true)
                        } catch (personalUnavailable: Exception) {
                            result.error(
                                "WHATSAPP_UNAVAILABLE",
                                "Install WhatsApp Business or WhatsApp to send the customer update.",
                                null
                            )
                        }
                    }
                } catch (error: Exception) {
                    result.error("WHATSAPP_SEND_FAILED", error.message ?: "Unable to prepare WhatsApp message.", null)
                }
            }
    }

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        createOmaNotificationChannels()
    }

    override fun onStart() {
        Log.i("OmaStartup", "MainActivity.onStart entering")
        super.onStart()
        Log.i("OmaStartup", "MainActivity.onStart completed")
    }

    private fun createOmaNotificationChannels() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        try {
            val manager = getSystemService(NotificationManager::class.java)
            if (manager == null) {
                Log.w("OmaStartup", "NotificationManager unavailable; continuing without custom channels")
                return
            }
            val audio = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build()
            val channels = listOf(
                Triple("oma_scanner_v3", "Oma scanner", "scanner_beep"),
                Triple("oma_arrival_sea_v3", "Sea shipment arrivals", "ship_horn"),
                Triple("oma_arrival_air_v3", "Air shipment arrivals", "airport_arrival"),
                Triple("oma_chat_v3", "Oma team chat", "chat_message")
            )
            for ((id, name, soundName) in channels) {
                try {
                    val sound = resources.getIdentifier(soundName, "raw", packageName)
                    val channel = NotificationChannel(id, name, NotificationManager.IMPORTANCE_HIGH)
                    channel.enableVibration(true)
                    if (sound != 0) {
                        val uri = android.net.Uri.parse("android.resource://" + packageName + "/" + sound)
                        channel.setSound(uri, audio)
                    }
                    manager.createNotificationChannel(channel)
                } catch (error: Exception) {
                    Log.w("OmaStartup", "Unable to create notification channel $id; continuing", error)
                }
            }
        } catch (error: Exception) {
            Log.w("OmaStartup", "Notification channel setup failed; continuing app startup", error)
        }
    }
}
