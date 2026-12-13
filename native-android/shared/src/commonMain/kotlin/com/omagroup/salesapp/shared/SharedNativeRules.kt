package com.omagroup.salesapp.shared

/** Public API shared with the SwiftUI client through the generated framework. */
object SharedNativeRules {
    fun versionLabel(): String = "shared-rules-v1"

    fun normalizeNigerianPhone(raw: String): String {
        val digits = raw.filter { it.isDigit() }
        return when {
            digits.length == 13 && digits.startsWith("234") -> "0" + digits.drop(3)
            digits.length == 10 -> "0" + digits
            else -> digits
        }
    }
}