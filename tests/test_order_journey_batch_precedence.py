from datetime import datetime, timedelta
from types import SimpleNamespace

import pytest

from app.models import ShipmentBatch
from app.services.journey import journey_for, manual_stages_for


def _sale_with_batch(mode, *, batch_status=None, manual_stage="consolidation"):
    created = datetime(2026, 12, 1, 9, 0, 0)
    batch_created = created + timedelta(hours=2)
    batch = SimpleNamespace(
        transport_mode=mode,
        status=batch_status or ShipmentBatch.STATUS_IN_TRANSIT,
        created_at=batch_created,
        arrived_at=batch_created + timedelta(days=30),
    )
    # Deliberately make the manual event later than batch assignment. This
    # reproduces the timestamp ordering bug seen in real order journeys.
    event = SimpleNamespace(
        stage=manual_stage,
        created_at=batch_created + timedelta(hours=1),
        id=1,
    )
    return SimpleNamespace(
        is_stock_sale=False,
        created_at=created,
        batch=batch,
        batch_assigned_at=batch_created,
        journey_events=[event],
        delivery=None,
        shipping_payment_settled=False,
        shipping_payment_settled_at=None,
        order_status="Pending",
    )


@pytest.mark.parametrize(
    ("mode", "expected_label"),
    [
        (ShipmentBatch.MODE_SEA, "On sea"),
        (ShipmentBatch.MODE_AIR, "On air"),
        (ShipmentBatch.MODE_AIR_EXPRESS, "On air"),
    ],
)
def test_departed_batch_overrides_later_consolidation_event(mode, expected_label):
    journey = journey_for(_sale_with_batch(mode))

    assert journey["current"] == "cross_border"
    assert journey["current_label"] == expected_label
    cross_border = next(step for step in journey["steps"] if step["key"] == "cross_border")
    assert cross_border["state"] == "current"


def test_arrived_batch_cannot_remain_at_consolidation():
    sale = _sale_with_batch(
        ShipmentBatch.MODE_SEA,
        batch_status=ShipmentBatch.STATUS_ARRIVED,
    )

    journey = journey_for(sale)

    assert journey["current"] == "awaiting_clearance"
    assert journey["current_label"] == "Awaiting customs clearance"


def test_departed_batch_hides_obsolete_manual_china_stages():
    sale = _sale_with_batch(ShipmentBatch.MODE_SEA)
    assert manual_stages_for(sale) == ()


def test_arrived_batch_moves_to_packing_after_shipping_settlement():
    sale = _sale_with_batch(ShipmentBatch.MODE_SEA, batch_status=ShipmentBatch.STATUS_ARRIVED)
    sale.delivery = None
    arrived = journey_for(sale)
    assert arrived["current"] == "awaiting_clearance"
    sale.shipping_payment_settled = True
    sale.shipping_payment_settled_at = sale.batch.arrived_at + timedelta(hours=3)
    packed = journey_for(sale)
    assert packed["current"] == "packing"


def test_return_in_progress_and_returned_are_visible_after_delivery():
    delivered_at = datetime(2026, 12, 10, 10, 0)
    return_started = delivered_at + timedelta(days=2)
    delivery = SimpleNamespace(
        status="Return in Progress",
        created_at=delivered_at - timedelta(hours=1),
        shipped_at=delivered_at - timedelta(days=1),
        delivered_at=delivered_at,
        returned_at=None,
        status_events=[SimpleNamespace(to_status="Return in Progress", created_at=return_started)],
    )
    sale = SimpleNamespace(
        is_stock_sale=True,
        created_at=delivered_at - timedelta(days=3),
        batch=None,
        journey_events=[],
        delivery=delivery,
        shipping_payment_settled=False,
        shipping_payment_settled_at=None,
        order_status="Delivered",
    )
    journey = journey_for(sale)
    assert journey["current"] == "return_in_progress"
    assert any(step["label"] == "Return in Progress" for step in journey["steps"])

    delivery.status = "Returned"
    delivery.returned_at = return_started + timedelta(days=1)
    journey = journey_for(sale)
    assert journey["current"] == "returned"
