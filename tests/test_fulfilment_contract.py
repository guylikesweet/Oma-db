from decimal import Decimal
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


def test_delivery_label_context_contains_consolidated_orders_and_other_recipients(monkeypatch):
    from app.services import labels

    settings = SimpleNamespace(business_phone="08000000000", business_address="Oma warehouse")
    monkeypatch.setattr(labels, "get_settings", lambda: settings)
    monkeypatch.setattr(labels, "get_logo_bytes", lambda: (None, None))
    monkeypatch.setattr(labels, "generate_barcode_png", lambda value: b"barcode")

    first = SimpleNamespace(
        order_id="OMB-FIRST",
        customer_name="Ada",
        customer_phone="08011111111",
        customer_address="First address",
        items=[SimpleNamespace(product=SimpleNamespace(name="Blue Dress"), product_id=1, variant_note="Blue", qty=2)],
    )
    second = SimpleNamespace(
        order_id="OMB-SECOND",
        customer_name="Bola",
        customer_phone="08022222222",
        customer_address="Second address",
        items=[SimpleNamespace(product=SimpleNamespace(name="White Shoe"), product_id=2, variant_note=None, qty=1)],
    )
    delivery = SimpleNamespace(
        sales=[first, second],
        delivery_address="Combined destination",
        package_weight_kg=Decimal("3.5"),
        package_dimensions="30x20x15 cm",
        shipped_at=None,
        remarks="Handle with care",
    )

    context = labels.get_label_context(delivery)

    assert context["is_consolidated"] is True
    assert context["order_count"] == 2
    assert context["order_id"] == "OMB-FIRST"
    assert context["other_order_ids"] == ["OMB-SECOND"]
    assert context["recipient_name"] == "Ada"
    assert context["recipient_phone"] == "08011111111"
    assert context["delivery_address"] == "Combined destination"
    assert context["weight"] == "3.5 kg"
    assert context["dimensions"] == "30x20x15 cm"
    assert "CONSOLIDATED BAG - 2 orders." in context["remarks"]
    assert "Bola (08022222222)" in context["remarks"]
    assert context["line_items"] == [
        {"product_name": "Blue Dress", "variant_note": "Blue", "qty": 2},
        {"product_name": "White Shoe", "variant_note": "N/A", "qty": 1},
    ]
    assert context["barcode_png"] == b"barcode"
