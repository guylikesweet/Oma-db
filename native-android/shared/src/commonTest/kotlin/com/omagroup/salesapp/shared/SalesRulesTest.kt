package com.omagroup.salesapp.shared

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class SalesRulesTest {
    @Test fun rejectsInvalidProductDrafts() {
        assertEquals("Product name is required.", ProductInputValidator.validate(ProductDraft(" ", 100.0, 0)))
        assertEquals("Opening stock cannot be negative.", ProductInputValidator.validate(ProductDraft("Bottle", 100.0, -1)))
    }

    @Test fun acceptsValidProductDraft() {
        assertNull(ProductInputValidator.validate(ProductDraft("Bottle", 100.0, 5)))
    }

    @Test fun saleRequiresCustomerState() {
        assertEquals("Customer state is required.", SaleInputValidator.validate(
            SaleDraft("Customer", "preorder", "Paid", listOf(SaleLineDraft(1, 1, 0.0)))
        ))
    }

    @Test fun paySmallSmallIsValidForPreorders() {
        assertNull(SaleInputValidator.validate(
            SaleDraft("Customer", "preorder", "Pay Small Small", listOf(SaleLineDraft(1, 1, 500.0)), "Lagos")
        ))
    }

    @Test fun paySmallSmallIsRejectedForStockSales() {
        assertEquals("Stock sales must be paid at checkout.", SaleInputValidator.validate(
            SaleDraft("Customer", "stock", "Pay Small Small", listOf(SaleLineDraft(1, 1, 500.0)), "Lagos")
        ))
    }

    @Test fun stockSaleMustBePaidAtCheckout() {
        val draft = SaleDraft("Customer", "stock", "Pending", listOf(SaleLineDraft(1, 1, 250.0)), "Lagos")
        assertEquals("Stock sales must be paid at checkout.", SaleInputValidator.validate(draft))
    }

    @Test fun rejectsEmptySaleAndAcceptsValidPreorder() {
        assertEquals("Add at least one product.", SaleInputValidator.validate(SaleDraft("Customer", "preorder", "Pending", emptyList(), "Lagos")))
        assertNull(SaleInputValidator.validate(SaleDraft("Customer", "preorder", "Pending", listOf(SaleLineDraft(2, 3, 500.0)), "Lagos")))
    }

    @Test fun stockSalePricingUsesExistingMarkupBandsAndSavedMarkup() {
        assertEquals(170.0, StockSalePricing.markupPercent(5000.0))
        assertEquals(150.0, StockSalePricing.markupPercent(7500.0))
        assertEquals(100.0, StockSalePricing.markupPercent(12000.0))
        assertEquals(25.0, StockSalePricing.markupPercent(1000.0, 25.0))
        assertEquals(2700.0, StockSalePricing.suggestedUnitPrice(1000.0))
    }

    @Test fun accessPolicyKeepsAdminFeaturesRestricted() {
        assertFalse(OmaAccessPolicy.canManageStaff(false))
        assertFalse(OmaAccessPolicy.canSeeInternalCosts(false))
        assertTrue(OmaAccessPolicy.canManageStaff(true))
    }
}
