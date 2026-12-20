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

from types import SimpleNamespace

from flask import Flask, g, jsonify

from app.access import require_admin_api


def test_admin_api_guard_rejects_staff_and_allows_admin():
    app = Flask(__name__)

    @require_admin_api
    def protected_action():
        return jsonify({"ok": True})

    with app.test_request_context("/"):
        g.api_user = SimpleNamespace(is_admin=False)
        response, status = protected_action()
        assert status == 403
        assert response.get_json()["error"] == "That action is restricted to admins."

    with app.test_request_context("/"):
        g.api_user = SimpleNamespace(is_admin=True)
        response = protected_action()
        assert response.status_code == 200
        assert response.get_json() == {"ok": True}


def test_fulfilment_drift_columns_match_the_orm():
    from app import db

    for table_name, columns in REQUIRED_COLUMNS.items():
        table = db.metadata.tables.get(table_name)
        if table is None:
            continue
        for column_name in columns:
            assert column_name in table.columns, f"{table_name}.{column_name} is missing from ORM metadata"
