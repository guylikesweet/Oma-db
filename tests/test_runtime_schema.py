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
