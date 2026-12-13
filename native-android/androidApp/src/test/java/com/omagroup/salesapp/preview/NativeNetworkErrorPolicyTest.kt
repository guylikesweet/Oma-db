package com.omagroup.salesapp.preview

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.io.IOException

class NativeNetworkErrorPolicyTest {
    @Test
    fun networkWriteFailureClearlyStatesThatItWasNotSavedOrQueued() {
        assertEquals(
            "No connection. This action was not saved or queued. Reconnect and retry.",
            NativeNetworkErrorPolicy.message(IOException("offline"))
        )
    }

    @Test
    fun serverAndBusinessErrorsKeepTheirOriginalMessages() {
        assertNull(NativeNetworkErrorPolicy.message(IllegalStateException("server rejected request")))
    }
}
