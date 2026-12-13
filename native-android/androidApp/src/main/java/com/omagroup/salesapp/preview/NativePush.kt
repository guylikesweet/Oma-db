package com.omagroup.salesapp.preview

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.media.AudioAttributes
import android.net.Uri
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import com.google.firebase.FirebaseApp
import com.google.firebase.FirebaseOptions
import com.google.firebase.messaging.FirebaseMessaging
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch

internal object NativePushTokenRegistrar {
    fun register(context: Context, api: OmaApi) {
        val options = firebaseOptions() ?: return
        val app = runCatching { FirebaseApp.getInstance() }.getOrElse {
            runCatching { FirebaseApp.initializeApp(context.applicationContext, options) }.getOrNull()
        } ?: return
        FirebaseMessaging.getInstance().token.addOnSuccessListener { token ->
            if (token.isNotBlank() && !TokenVault.read(context).isNullOrBlank()) {
                CoroutineScope(Dispatchers.IO).launch {
                    val previousToken = TokenVault.readSecureValue(context, "push_fcm_token")
                    val registered = runCatching {
                        api.registerPushDevice(token, "android", "native-1", previousToken)
                    }.isSuccess
                    // Keep the old value until the server has atomically retired
                    // it. A failed registration is retried on the next app start.
                    if (registered) {
                        runCatching {
                            TokenVault.saveSecureValueDurable(context, "push_fcm_token", token)
                        }
                    }
                }
            }
        }
    }

    fun registerRefreshedToken(context: Context, token: String) {
        if (token.isBlank() || TokenVault.read(context).isNullOrBlank()) return
        CoroutineScope(Dispatchers.IO).launch {
            val previousToken = TokenVault.readSecureValue(context, "push_fcm_token")
            val registered = runCatching {
                OmaApi(context).registerPushDevice(token, "android", "native-1", previousToken)
            }.isSuccess
            if (registered) {
                runCatching {
                    TokenVault.saveSecureValueDurable(context, "push_fcm_token", token)
                }
            }
        }
    }

    private fun firebaseOptions(): FirebaseOptions? {
        val apiKey = BuildConfig.FCM_API_KEY
        val appId = BuildConfig.FCM_APP_ID
        val senderId = BuildConfig.FCM_MESSAGING_SENDER_ID
        val projectId = BuildConfig.FCM_PROJECT_ID
        if (listOf(apiKey, appId, senderId, projectId).any { it.isBlank() }) return null
        return FirebaseOptions.Builder()
            .setApiKey(apiKey)
            .setApplicationId(appId)
            .setGcmSenderId(senderId)
            .setProjectId(projectId)
            .build()
    }
}

internal fun nativeNotificationChannelId(eventType: String?, transportMode: String?): String {
    val type = eventType?.lowercase().orEmpty()
    val mode = transportMode?.lowercase().orEmpty()
    return when {
        type == "chat_message" || type == "chat_reaction" -> "oma_chat_v3"
        mode.startsWith("air") -> "oma_arrival_air_v3"
        mode == "sea" -> "oma_arrival_sea_v3"
        else -> "oma_scanner_v3"
    }
}

internal object NativeNotificationDeduper {
    private const val PREFS = "oma_notification_delivery"
    private const val PREFIX = "delivered_"
    private const val RETENTION_MS = 7L * 24 * 60 * 60 * 1000

    @Synchronized
    fun shouldDisplay(context: Context, notificationId: String?): Boolean {
        val id = notificationId?.trim()?.takeIf { it.isNotEmpty() && it.length <= 128 }
            ?: return true
        val preferences = context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val key = PREFIX + id
        if (preferences.contains(key)) return false

        val now = System.currentTimeMillis()
        val editor = preferences.edit().putLong(key, now)
        preferences.all.forEach { (storedKey, value) ->
            if (storedKey.startsWith(PREFIX) && value is Long && now - value > RETENTION_MS) {
                editor.remove(storedKey)
            }
        }
        return editor.commit()
    }
}

internal class OmaFirebaseMessagingService : FirebaseMessagingService() {
    override fun onNewToken(token: String) {
        NativePushTokenRegistrar.registerRefreshedToken(applicationContext, token)
    }

    override fun onMessageReceived(message: RemoteMessage) {
        val data = message.data
        val title = data["title"] ?: message.notification?.title ?: "OmaSales"
        val body = data["body"] ?: message.notification?.body
            ?: data["message_content"] ?: "You have a new business update."
        val sound = data["sound"] ?: "scanner_beep"
        val eventType = data["type"]?.lowercase().orEmpty()
        val transportMode = data["transport_mode"]?.lowercase().orEmpty()
        val isChat = eventType == "chat_message" || eventType == "chat_reaction"
        val stableNotificationId = data["notification_id"]?.trim()?.takeIf { it.isNotEmpty() }
        if (!NativeNotificationDeduper.shouldDisplay(this, stableNotificationId)) return
        val notificationId = stableNotificationId?.toIntOrNull()
            ?: stableNotificationId?.hashCode()
            ?: (System.currentTimeMillis() and 0x7fffffff).toInt()
        val channelId = nativeNotificationChannelId(eventType, transportMode)
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            manager.getNotificationChannel(channelId) == null
        ) {
            val channel = NotificationChannel(
                channelId,
                when (sound) {
                    "ship_horn" -> "Shipment arrivals"
                    "airport_arrival" -> "Air shipment arrivals"
                    "chat_message" -> "Team chat"
                    else -> "OmaSales updates"
                },
                NotificationManager.IMPORTANCE_HIGH
            )
            val soundResource = when (sound) {
                "ship_horn" -> R.raw.ship_horn
                "airport_arrival" -> R.raw.airport_arrival
                "chat_message" -> R.raw.chat_message
                else -> R.raw.scanner_beep
            }
            val soundUri = Uri.parse("android.resource://$packageName/$soundResource")
            val audioAttributes = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build()
            channel.setSound(soundUri, audioAttributes)
            manager.createNotificationChannel(channel)
        }
        val intent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra("oma_notification_type", data["type"])
            putExtra("oma_batch_id", data["batch_id"]?.toIntOrNull() ?: -1)
            putExtra("oma_message_id", data["chat_message_id"]?.toIntOrNull() ?: -1)
            putExtra("oma_delivery_id", data["delivery_id"]?.toIntOrNull() ?: -1)
        }
        val pendingIntent = PendingIntent.getActivity(
            this,
            notificationId,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val notification = NotificationCompat.Builder(this, channelId)
            .setSmallIcon(applicationInfo.icon)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setContentIntent(pendingIntent)
            .setAutoCancel(true)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .build()
        manager.notify(notificationId, notification)
    }
}
