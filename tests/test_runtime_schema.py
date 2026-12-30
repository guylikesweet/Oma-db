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

    required = REQUIRED_COLUMNS["profit_allocation_disbursements"]
    for column in (
        "status", "sent_to_accounts_at", "sent_to_accounts_by_user_id",
        "dispensed_at", "dispensed_by_user_id",
    ):
        assert column in required

    source = Path("scripts/repair_runtime_schema.py").read_text()
    assert "CREATE TABLE IF NOT EXISTS public.profit_allocation_disbursements" in source
    assert "uq_profit_disbursement_period_bucket" in source
    assert "ck_profit_disbursement_status" in source
    assert "sent_to_accounts_at = COALESCE(sent_to_accounts_at, disbursed_at)" in source
    assert "dispensed_at = CASE" in source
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



def test_runtime_schema_guard_repairs_catalog_pdf_schema():
    required = REQUIRED_COLUMNS["product_catalogs"]
    assert "next_pdf_version" in required
    assert "tagline" in required
    assert "about_text" in required
    assert "updated_at" in REQUIRED_COLUMNS["app_settings"]
    source = __import__("pathlib").Path("scripts/repair_runtime_schema.py").read_text()
    assert "CREATE TABLE IF NOT EXISTS public.product_catalog_pdfs" in source
    assert "settings_updated_at TIMESTAMP" in source


def test_delivery_photo_bytes_are_excluded_from_mobile_json_payload():
    from app.models import Delivery, _model_payload

    delivery = Delivery()
    delivery.opened_photo_data = b"opened"
    delivery.sealed_photo_data = b"sealed"
    delivery.collage_photo_data = b"collage"
    payload = _model_payload(delivery)

    assert "opened_photo_data" not in payload
    assert "sealed_photo_data" not in payload
    assert "collage_photo_data" not in payload
