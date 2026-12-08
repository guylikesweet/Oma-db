from app.models import Delivery, DeliveryStatusEvent
from scripts.repair_runtime_schema import REQUIRED_COLUMNS


def test_delivery_tracking_fields_are_in_runtime_schema_repair():
    required = REQUIRED_COLUMNS["deliveries"]
    for name in (
        "courier_name",
        "courier_phone",
        "recipient_name",
        "proof_reference",
        "failure_reason",
    ):
        assert name in required
        assert name in Delivery.__table__.columns


def test_delivery_status_history_model_is_registered():
    assert DeliveryStatusEvent.__tablename__ == "delivery_status_events"
    assert {
        "delivery_id",
        "from_status",
        "to_status",
        "note",
        "changed_by_user_id",
        "created_at",
    }.issubset(DeliveryStatusEvent.__table__.columns.keys())
