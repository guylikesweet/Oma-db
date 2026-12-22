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
