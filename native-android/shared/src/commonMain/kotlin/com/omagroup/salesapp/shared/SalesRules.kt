package com.omagroup.salesapp.shared

data class ProductDraft(
    val name: String,
    val sellingPrice: Double,
    val openingStock: Int
)

data class SaleLineDraft(
    val productId: Int,
    val quantity: Int,
    val unitPrice: Double
)

data class SaleDraft(
    val customerName: String,
    val saleType: String,
    val paymentStatus: String,
    val lines: List<SaleLineDraft>,
    val customerState: String = ""
)

object ProductInputValidator {
    fun validate(draft: ProductDraft): String? = when {
        draft.name.isBlank() -> "Product name is required."
        !draft.sellingPrice.isFinite() || draft.sellingPrice < 0.0 -> "Selling price must be a valid non-negative amount."
        draft.openingStock < 0 -> "Opening stock cannot be negative."
        else -> null
    }
}

object SaleInputValidator {
    fun validate(draft: SaleDraft): String? = when {
        draft.customerName.isBlank() -> "Customer name is required."
        draft.customerState.isBlank() -> "Customer state is required."
        draft.saleType !in setOf("preorder", "stock") -> "Choose a valid sale type."
        draft.paymentStatus !in setOf("Paid", "Pending", "Pay Small Small") -> "Choose a valid payment status."
        draft.saleType == "stock" && draft.paymentStatus != "Paid" -> "Stock sales must be paid at checkout."
        draft.lines.isEmpty() -> "Add at least one product."
        draft.lines.any { it.productId <= 0 || it.quantity <= 0 } -> "Every sale line needs a product and a positive quantity."
        draft.lines.any { !it.unitPrice.isFinite() || it.unitPrice < 0.0 } -> "Every sale line needs a valid unit price."
        else -> null
    }
}

object OmaAccessPolicy {
    fun canManageCompanySettings(isAdmin: Boolean): Boolean = isAdmin
    fun canManageStaff(isAdmin: Boolean): Boolean = isAdmin
    fun canSeeInternalCosts(isAdmin: Boolean): Boolean = isAdmin
}


object StockSalePricing {
    fun markupPercent(cost: Double, savedMarkup: Double? = null): Double? {
        if (!cost.isFinite() || cost <= 0.0) return null
        if (savedMarkup != null && savedMarkup.isFinite() && savedMarkup >= 0.0) return savedMarkup
        return when {
            cost <= 5000.0 -> 170.0
            cost <= 10000.0 -> 150.0
            else -> 100.0
        }
    }

    fun suggestedUnitPrice(cost: Double, savedMarkup: Double? = null): Double? {
        val markup = markupPercent(cost, savedMarkup) ?: return null
        return kotlin.math.round(cost * (100.0 + markup) / 100.0)
    }
}
