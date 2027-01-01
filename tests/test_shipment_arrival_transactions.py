from decimal import Decimal
from types import SimpleNamespace

import pytest

from app import create_app, db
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
        db.create_all()
        item = SimpleNamespace(
            line_cbm=Decimal("1"),
            product_name_snapshot="Arrival transaction product",
            shipping_cost_before_discount=None,
            shipping_discount_amount=Decimal("0"),
            actual_shipping_cost=None,
        )
        sale = SimpleNamespace(
            id=101,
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
        audit_events = []
        monkeypatch.setattr(
            shipment_batches,
            "record_audit",
            lambda *args, **kwargs: audit_events.append((args, kwargs)),
        )
        monkeypatch.setattr(shipment_batches, "refresh_sale_profit", lambda *args, **kwargs: None)

        import app.services.sales as sales_service
        monkeypatch.setattr(sales_service, "line_shipping_cost", lambda *args: Decimal("500"))
        monkeypatch.setattr(sales_service, "item_volumetric_kg", lambda item: Decimal("0"))
        monkeypatch.setattr(sales_service, "item_weight_kg", lambda item: Decimal("1"))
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
        assert len(audit_events) == 1

        # A repeated arrival is rejected before any second audit or
        # notification-producing event can be queued.
        with pytest.raises(
            shipment_batches.BatchValidationError,
            match="must be 'In Transit'",
        ):
            shipment_batches.mark_arrived(17, commit=False)
        assert len(audit_events) == 1
        assert commits == []
        assert flushes == []



def test_mark_unarrived_can_leave_reversal_commit_to_mobile_idempotency_transaction(monkeypatch):
    from datetime import datetime

    app = create_app(TestConfig)
    with app.app_context():
        item = SimpleNamespace(
            shipping_cost_before_discount=Decimal("500"),
            shipping_discount_amount=Decimal("0"),
            actual_shipping_cost=Decimal("500"),
        )
        sale = SimpleNamespace(
            id=99,
            shipping_payment_settled=False,
            delivery_id=None,
            actual_shipping_cost=Decimal("500"),
            shipping_cost_before_discount=Decimal("500"),
            shipping_discount_amount=Decimal("0"),
            items=[item],
            subtotal_amount=Decimal("1000"),
            total_amount=Decimal("1500"),
        )
        batch = SimpleNamespace(
            id=18,
            status=ShipmentBatch.STATUS_ARRIVED,
            transport_mode=ShipmentBatch.MODE_SEA,
            sales=[sale],
            arrived_at=datetime(2026, 12, 1),
        )

        monkeypatch.setattr(
            shipment_batches.ShipmentBatch,
            "query",
            SimpleNamespace(get=lambda batch_id: batch),
        )
        monkeypatch.setattr(shipment_batches, "record_audit", lambda *args, **kwargs: None)
        monkeypatch.setattr(shipment_batches, "refresh_sale_profit", lambda *args, **kwargs: None)
        monkeypatch.setattr(shipment_batches, "SaleJourneyEvent", lambda **kwargs: SimpleNamespace(**kwargs))
        monkeypatch.setattr(shipment_batches.db.session, "add", lambda row: None)

        commits = []
        monkeypatch.setattr(shipment_batches.db.session, "commit", lambda: commits.append(True))

        result = shipment_batches.mark_unarrived(18, user_id=7, commit=False)

        assert result is batch
        assert batch.status == ShipmentBatch.STATUS_IN_TRANSIT
        assert batch.arrived_at is None
        assert sale.actual_shipping_cost is None
        assert sale.shipping_payment_settled is False
        assert sale.total_amount == Decimal("1000")
        assert commits == []
