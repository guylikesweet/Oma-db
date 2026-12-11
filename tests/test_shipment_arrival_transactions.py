from decimal import Decimal
from types import SimpleNamespace

from app import create_app
from app.models import ShipmentBatch
from app.services import shipment_batches


class TestConfig:
    SECRET_KEY = "shipment-transaction-test"
    SQLALCHEMY_DATABASE_URI = "sqlite:///:memory:"
    SQLALCHEMY_TRACK_MODIFICATIONS = False
    TESTING = True


def test_mark_arrived_can_leave_commit_to_mobile_idempotency_transaction(monkeypatch):
    app = create_app(TestConfig)
    with app.app_context():
        item = SimpleNamespace(
            line_cbm=Decimal("1"),
            shipping_cost_before_discount=None,
            shipping_discount_amount=Decimal("0"),
            actual_shipping_cost=None,
        )
        sale = SimpleNamespace(
            items=[item],
            subtotal_amount=Decimal("1000"),
            shipping_cost_before_discount=None,
            shipping_discount_amount=Decimal("0"),
            actual_shipping_cost=None,
            total_amount=Decimal("1000"),
        )
        batch = SimpleNamespace(
            id=17,
            status=ShipmentBatch.STATUS_IN_TRANSIT,
            transport_mode=ShipmentBatch.MODE_SEA,
            sales=[sale],
            arrived_at=None,
            name="Arrival transaction test",
        )

        monkeypatch.setattr(
            shipment_batches.ShipmentBatch,
            "query",
            SimpleNamespace(get=lambda batch_id: batch),
        )
        monkeypatch.setattr(shipment_batches, "get_volume_rate", lambda *args: Decimal("500"))
        monkeypatch.setattr(shipment_batches, "get_rate_per_kg", lambda: Decimal("0"))
        monkeypatch.setattr(shipment_batches, "record_audit", lambda *args, **kwargs: None)
        monkeypatch.setattr(shipment_batches, "refresh_sale_profit", lambda *args, **kwargs: None)

        import app.services.sales as sales_service
        monkeypatch.setattr(sales_service, "line_shipping_cost", lambda *args: Decimal("500"))
        monkeypatch.setattr(sales_service, "item_volumetric_kg", lambda item: Decimal("0"))
        monkeypatch.setattr(sales_service, "item_weight_kg", lambda item: Decimal("0"))
        monkeypatch.setattr(sales_service, "shared_space_discount_for_line", lambda *args: Decimal("0"))

        commits = []
        flushes = []
        monkeypatch.setattr(shipment_batches.db.session, "commit", lambda: commits.append(True))
        monkeypatch.setattr(shipment_batches, "flush_outbox", lambda: flushes.append(True))

        result = shipment_batches.mark_arrived(17, commit=False)

        assert result is batch
        assert batch.status == ShipmentBatch.STATUS_ARRIVED
        assert sale.actual_shipping_cost == Decimal("500")
        assert commits == []
        assert flushes == []
