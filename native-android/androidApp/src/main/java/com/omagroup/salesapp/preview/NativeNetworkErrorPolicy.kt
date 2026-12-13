package com.omagroup.salesapp.preview

import java.io.IOException

internal object NativeNetworkErrorPolicy {
    fun message(error: Throwable): String? =
        if (error is IOException) "No connection. This action was not saved or queued. Reconnect and retry."
        else null
}
