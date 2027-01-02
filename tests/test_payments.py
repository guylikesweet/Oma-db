from datetime import datetime, timedelta
from decimal import Decimal
from types import SimpleNamespace

import pytest

from app.models import ShipmentBatch
from app.services.payments import (
    PaymentError, build_batch_payment_reminders, batch_reminder_delay_days,
)
from app.services.notifications import NotificationError, build_batch_arrival_notices


def _sale(sale_id, phone, subtotal, paid, qty, estimate=0):
    item = SimpleNamespace(
        qty=qty,
        line_weight_kg=Decimal("1"),
        actual_weight_kg_snapshot=Decimal("1"),
        product=SimpleNamespace(name="Test product", actual_weight_kg=Decimal("1")),
    )
    payment_rows = [SimpleNamespace(amount=Decimal(str(paid)))] if paid else []
    return SimpleNamespace(
        id=sale_id,
        order_id=f"OMB-{sale_id}",
        is_stock_sale=False,
        order_status="New",
        customer_phone=phone,
        customer_name="Ada",
        subtotal_amount=Decimal(str(subtotal)),
        estimated_shipping_cost=Decimal(str(estimate)),
        estimated_shipping_sea=None,
        estimated_shipping_air=None,
        estimated_shipping_sea_volume=None,
        estimated_shipping_sea_weight=None,
        estimated_shipping_air_volume=None,
        estimated_shipping_air_weight=None,
        payments=payment_rows,
        items=[item],
    )


def test_sea_batch_payment_reminders_require_45_days():
    created = datetime(2026, 1, 1)
    batch = SimpleNamespace(
        status=ShipmentBatch.STATUS_IN_TRANSIT,
        is_air=False,
        transport_mode=ShipmentBatch.MODE_SEA,
        created_at=created,
        sales=[_sale(30, "08012345678", 10000, 0, 1, 500)],
    )
    with pytest.raises(PaymentError, match="45 days"):
        build_batch_payment_reminders(batch, now=created + timedelta(days=44))
    assert len(build_batch_payment_reminders(batch, now=created + timedelta(days=45))) == 1


def test_batch_payment_reminders_merge_normalized_phone_within_one_batch():
    created = datetime(2026, 1, 1)
    batch = SimpleNamespace(
        status=ShipmentBatch.STATUS_IN_TRANSIT,
        is_air=False,
        created_at=created,
        sales=[
            _sale(1, "08012345678", 20000, 5000, 2, 1500),
            _sale(2, "+234 801 234 5678", 10000, 10000, 1, 700),
            _sale(3, "", 5000, 0, 1, 200),
        ],
    )
    notices = build_batch_payment_reminders(batch, now=created + timedelta(days=45))
    assert len(notices) == 1
    notice = notices[0]
    assert notice["phone"] == "2348012345678"
    assert notice["sale_ids"] == [1, 2]
    assert notice["piece_count"] == 3
    assert notice["product_outstanding"] == 15000
    assert notice["estimated_shipping"] == 2200
    assert notice["daily_demurrage"] == 450
    assert "5 days" in notice["message"]
    assert "day 6" in notice["message"]


def test_same_customer_in_different_batches_gets_separate_notices():
    created = datetime(2026, 1, 1)
    first = SimpleNamespace(
        status=ShipmentBatch.STATUS_IN_TRANSIT,
        is_air=False,
        created_at=created,
        sales=[_sale(1, "08012345678", 10000, 0, 1)],
    )
    second = SimpleNamespace(
        status=ShipmentBatch.STATUS_IN_TRANSIT,
        is_air=False,
        created_at=created,
        sales=[_sale(2, "2348012345678", 15000, 5000, 2)],
    )
    now = created + timedelta(days=46)
    one = build_batch_payment_reminders(first, now=now)
    two = build_batch_payment_reminders(second, now=now)
    assert len(one) == len(two) == 1
    assert one[0]["sale_ids"] == [1]
    assert two[0]["sale_ids"] == [2]
    assert one[0]["phone"] == two[0]["phone"]



def test_first_payment_minimum_uses_supplier_cost_plus_packing_and_excludes_shipping():
    from app.api import _first_payment_minimum

    sale = SimpleNamespace(is_stock_sale=False, items=[
        SimpleNamespace(supplier_cost=Decimal("5500"), packing_cost=Decimal("600"), qty=1),
        SimpleNamespace(supplier_cost=Decimal("2400"), packing_cost=Decimal("400"), qty=1),
    ])
    # 5,500 + 600 + 2,400 + 400 = 8,900; rounded to nearest thousand.
    assert _first_payment_minimum(sale) == Decimal("9000")


def test_first_payment_minimum_uses_supplier_cost_not_landed_cost():
    from app.api import _first_payment_minimum

    item = SimpleNamespace(
        supplier_cost=Decimal("5000"), packing_cost=Decimal("500"),
        unit_cost=Decimal("12000"), qty=2,
    )
    sale = SimpleNamespace(is_stock_sale=False, items=[item])
    assert _first_payment_minimum(sale) == Decimal("11000")


def test_first_payment_minimum_does_not_500_when_legacy_packing_rate_is_missing(monkeypatch):
    import app.api as api

    from app import create_app

    class TestConfig:
        SECRET_KEY = "test-secret"
        SQLALCHEMY_DATABASE_URI = "sqlite:///:memory:"
        SQLALCHEMY_TRACK_MODIFICATIONS = False
        TESTING = True

    app = create_app(TestConfig)
    monkeypatch.setattr(api, "get_rate_per_kg", lambda: (_ for _ in ()).throw(RuntimeError("settings unavailable")))
    item = SimpleNamespace(
        supplier_cost=Decimal("5500"), packing_cost=None,
        unit_cost=Decimal("9000"), line_weight_kg=Decimal("2"), qty=1,
        product=None, id=77,
    )
    sale = SimpleNamespace(id=123, is_stock_sale=False, items=[item])
    with app.app_context():
        assert api._first_payment_minimum(sale) == Decimal("6000")


def test_first_payment_minimum_is_zero_for_stock_sales():
    from app.api import _first_payment_minimum

    sale = SimpleNamespace(is_stock_sale=True, items=[
        SimpleNamespace(supplier_cost=Decimal("5000"), packing_cost=Decimal("500"), qty=1)
    ])
    assert _first_payment_minimum(sale) == Decimal("0")


def test_partial_order_can_receive_server_order_receipt_after_verified_payment():
    from app.services.invoices import receipt_block_reason

    sale = SimpleNamespace(
        order_status="New",
        payment_status="Partially Paid",
        payments=[SimpleNamespace(amount=Decimal("5000"))],
    )
    assert receipt_block_reason(sale) is None


def test_batch_reminders_use_the_batch_transport_estimate():
    created = datetime(2026, 1, 1)
    sale = _sale(9, "08012345678", 10000, 0, 1, estimate=100)
    sale.estimated_shipping_sea = Decimal("1200")
    sale.estimated_shipping_air = Decimal("3400")
    sea = SimpleNamespace(
        status=ShipmentBatch.STATUS_IN_TRANSIT,
        is_air=False,
        created_at=created,
        sales=[sale],
    )
    air = SimpleNamespace(
        status=ShipmentBatch.STATUS_IN_TRANSIT,
        is_air=True,
        created_at=created,
        sales=[sale],
    )
    now = created + timedelta(days=45)
    assert build_batch_payment_reminders(sea, now=now)[0]["estimated_shipping"] == 1200
    assert build_batch_payment_reminders(air, now=now)[0]["estimated_shipping"] == 3400


def test_voided_duplicate_payment_does_not_reduce_outstanding_balance():
    from app.services.payments import _paid, _balance

    sale = SimpleNamespace(
        subtotal_amount=Decimal("11000"),
        payments=[
            SimpleNamespace(amount=Decimal("11000"), voided_at=None),
            SimpleNamespace(amount=Decimal("11000"), voided_at=datetime(2026, 11, 29)),
        ],
    )
    assert _paid(sale) == Decimal("11000")
    assert _balance(sale) == Decimal("0")


def test_voided_only_payment_leaves_full_product_balance():
    from app.services.payments import _paid, _balance

    sale = SimpleNamespace(
        subtotal_amount=Decimal("11000"),
        payments=[SimpleNamespace(amount=Decimal("11000"), voided_at=datetime(2026, 11, 29))],
    )
    assert _paid(sale) == Decimal("0")
    assert _balance(sale) == Decimal("11000")


def test_voided_only_payment_does_not_unlock_order_receipt():
    from app.services.invoices import receipt_block_reason

    sale = SimpleNamespace(
        order_status="New",
        payment_status="Pending",
        payments=[SimpleNamespace(amount=Decimal("11000"), voided_at=datetime(2026, 11, 29))],
    )
    assert receipt_block_reason(sale) == "A receipt is available after the first verified payment is recorded."



def test_batch_reminder_shows_saved_volume_and_weight_components_and_volume_only_discount():
    created = datetime(2026, 1, 1)
    sale = _sale(15, "08012345678", 10000, 0, 1, estimate=1500)
    sale.estimated_shipping_sea = Decimal("1500")
    sale.estimated_shipping_sea_volume = Decimal("1000")
    sale.estimated_shipping_sea_weight = Decimal("500")
    item = SimpleNamespace(
        qty=1,
        product=SimpleNamespace(name="Shared-space product"),
        shared_space_eligible=True,
        shared_space_discount_percent=Decimal("20"),
        line_shipping_volume_estimate_sea=Decimal("1000"),
        line_shipping_volume_estimate_air=None,
    )
    sale.items = [item]
    batch = SimpleNamespace(
        status=ShipmentBatch.STATUS_IN_TRANSIT,
        is_air=False,
        transport_mode="sea",
        created_at=created,
        sales=[sale],
    )
    notice = build_batch_payment_reminders(batch, now=created + timedelta(days=45))[0]
    assert notice["estimated_shipping_volume"] == 1000
    assert notice["estimated_shipping_weight"] == 500
    assert notice["estimated_shipping"] == 1500
    assert notice["estimated_shipping_discount"] == 200
    assert notice["estimated_shipping_after_discount"] == 1300
    assert "CBM freight: NGN 1,000.00" in notice["message"]
    assert "Sea packing: NGN 500.00" in notice["message"]
    assert "Sea packing and all Air freight are not discounted" in notice["message"]

def test_express_air_reminder_is_ready_after_five_days(monkeypatch):
    import app.services.rates as rates

    monkeypatch.setattr(
        rates, "get_air_rate_for_month",
        lambda *args, **kwargs: Decimal("1000"),
    )
    created = datetime(2026, 1, 1)
    batch = SimpleNamespace(
        status=ShipmentBatch.STATUS_IN_TRANSIT,
        is_air=True,
        transport_mode=ShipmentBatch.MODE_AIR_EXPRESS,
        mode_label="Express Air",
        created_at=created,
        sales=[_sale(21, "08012345678", 10000, 0, 1, 500)],
    )
    with pytest.raises(PaymentError, match="5 days"):
        build_batch_payment_reminders(batch, now=created + timedelta(days=4))
    assert len(build_batch_payment_reminders(batch, now=created + timedelta(days=5))) == 1


def test_stock_only_batch_never_has_customer_payment_reminders():
    from app.services.payments import batch_has_customer_preorders
    created = datetime(2026, 1, 1)
    batch = SimpleNamespace(
        status=ShipmentBatch.STATUS_IN_TRANSIT,
        is_air=False,
        transport_mode=ShipmentBatch.MODE_SEA,
        created_at=created,
        sales=[],
    )
    assert batch_has_customer_preorders(batch) is False
    with pytest.raises(PaymentError, match="stock-only"):
        build_batch_payment_reminders(batch, now=created + timedelta(days=100))

def test_stock_only_arrived_batch_has_no_customer_arrival_notifications():
    batch = SimpleNamespace(
        status=ShipmentBatch.STATUS_ARRIVED,
        sales=[],
    )
    with pytest.raises(NotificationError, match="stock-only"):
        build_batch_arrival_notices(batch)

def test_reminder_delay_is_selected_from_shipping_mode():
    assert batch_reminder_delay_days(SimpleNamespace(transport_mode=ShipmentBatch.MODE_SEA)) == 45
    assert batch_reminder_delay_days(SimpleNamespace(transport_mode=ShipmentBatch.MODE_AIR)) == 10
    assert batch_reminder_delay_days(SimpleNamespace(transport_mode=ShipmentBatch.MODE_AIR_EXPRESS)) == 5
