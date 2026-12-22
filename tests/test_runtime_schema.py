from scripts.repair_runtime_schema import REQUIRED_COLUMNS


def test_runtime_schema_guard_repairs_payment_void_columns():
    required = REQUIRED_COLUMNS["sale_payments"]
    assert "voided_at" in required
    assert "voided_by_user_id" in required
    assert "void_reason" in required


def test_runtime_schema_guard_repairs_notification_outbox_claim_columns():
    required = REQUIRED_COLUMNS["notification_outbox"]
    assert "claimed_at" in required
    assert "read_at" in required


def test_runtime_schema_guard_repairs_profit_allocation_disbursements():
    from pathlib import Path

    source = Path("scripts/repair_runtime_schema.py").read_text()
    assert "CREATE TABLE IF NOT EXISTS public.profit_allocation_disbursements" in source
    assert "uq_profit_disbursement_period_bucket" in source
    assert "uq_profit_disbursement_reference" not in source or "transaction_reference VARCHAR(160) NOT NULL UNIQUE" in source


def test_runtime_schema_guard_repairs_profit_allocation_reversal_columns():
    required = REQUIRED_COLUMNS["profit_allocations"]
    assert "reversed_at" in required
    assert "reversal_reason" in required
    assert "owner_salary_dispensed_at" in required
    assert "business_growth_dispensed_at" in required
    assert "tax_emergency_dispensed_at" in required
    assert "sale_order_id" in required
    assert "sale_customer_name" in required
    assert "owner_salary_disbursed_amount" in required
    assert "business_growth_disbursed_amount" in required
    assert "tax_emergency_disbursed_amount" in required


def test_runtime_schema_guard_creates_profit_allocation_adjustment_ledger():
    from pathlib import Path

    source = Path("scripts/repair_runtime_schema.py").read_text()
    assert "CREATE TABLE IF NOT EXISTS public.profit_allocation_adjustments" in source
    assert "source_key VARCHAR(120) NOT NULL UNIQUE" in source



def test_runtime_schema_guard_repairs_delivery_preparation_and_photo_columns():
    required = REQUIRED_COLUMNS["deliveries"]
    for column in (
        "package_weight_kg", "package_dimensions", "package_length_cm",
        "package_width_cm", "package_height_cm", "delivery_type",
        "route_type", "logistics_company_id", "courier_tracking_number",
        "customer_contact_phone", "customer_sale_phone_snapshot",
        "customer_phone_confirmed", "expected_delivery_at",
        "opened_photo_data", "opened_photo_mimetype",
        "sealed_photo_data", "sealed_photo_mimetype",
        "collage_photo_data", "collage_photo_mimetype",
    ):
        assert column in required
