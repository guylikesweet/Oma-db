package com.omagroup.salesapp.shared

/**
 * Small shared foundation for platform-independent OmaSales rules and metadata.
 * Keep UI code platform-native: Jetpack Compose on Android and SwiftUI on iOS.
 */
expect fun platformName(): String

object OmaSalesEnvironment {
    const val PRODUCT_NAME = "OmaSales"
    const val API_BASE_URL = "https://oma-db.onrender.com/api"
    const val MIN_SUPPORTED_ANDROID_API = 34
}

/**
 * Stable navigation destinations shared by the native clients.
 * This deliberately contains no UI framework types.
 */
enum class AppDestination {
    HOME,
    SALES,
    PRODUCTS,
    MORE
}

/**
 * Input validation shared by Android and iOS before API integration is added.
 */
object LoginInputValidator {
    fun isValid(username: String, password: String): Boolean =
        username.isNotBlank() && password.isNotBlank()
}
