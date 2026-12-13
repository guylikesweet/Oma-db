package com.omagroup.salesapp.preview

internal object NativeOfflineIdentity {
    fun scopedKey(base: String, ownerUserId: Int): String {
        require(ownerUserId > 0) { "Offline sync data must be scoped to a signed-in staff account." }
        return "${base}_${ownerUserId}"
    }

    fun isDuplicateOperation(
        ownerUserId: Int,
        existingOwnerUserId: Int,
        operationId: String,
        existingOperationId: String,
    ): Boolean = ownerUserId == existingOwnerUserId && operationId == existingOperationId
}
