from decimal import Decimal
from types import SimpleNamespace

from app.services.sales import shared_space_discount_for_line
from app.models import ShipmentBatch


def test_shared_space_discount_applies_only_to_sea_volume_freight():
    item = SimpleNamespace(
        shared_space_eligible=True,
        shared_space_discount_percent=Decimal("20"),
        line_cbm=Decimal("1.000000"),
        line_volumetric_kg=Decimal("10"),
        line_weight_kg=Decimal("12"),
    )

    # 20% of the CBM freight (₦600,000), not the separate weight-based packing fee.
    assert shared_space_discount_for_line(
        item, ShipmentBatch.MODE_SEA, Decimal("600000")
    ) == Decimal("120000.00")


def test_shared_space_discount_applies_to_air_volumetric_freight():
    item = SimpleNamespace(
        shared_space_eligible=True,
        shared_space_discount_percent=Decimal("20"),
        line_cbm=Decimal("1"),
        line_volumetric_kg=Decimal("5"),
        line_weight_kg=Decimal("12"),
    )

    assert shared_space_discount_for_line(
        item, ShipmentBatch.MODE_AIR, Decimal("3000")
    ) == Decimal("3000.00")


def test_ineligible_product_line_receives_no_shared_space_discount():
    item = SimpleNamespace(
        shared_space_eligible=False,
        shared_space_discount_percent=Decimal("20"),
        line_cbm=Decimal("1"),
        line_volumetric_kg=Decimal("5"),
    )

    assert shared_space_discount_for_line(
        item, ShipmentBatch.MODE_SEA, Decimal("600000")
    ) == Decimal("0")

def test_shared_space_discount_zero_and_full_rate_boundaries():
    eligible = SimpleNamespace(
        shared_space_eligible=True, shared_space_discount_percent=Decimal("0"),
        line_cbm=Decimal("1"), line_volumetric_kg=Decimal("5"), line_weight_kg=Decimal("12"),
    )
    assert shared_space_discount_for_line(eligible, ShipmentBatch.MODE_SEA, Decimal("600000")) == Decimal("0")

    eligible.shared_space_discount_percent = Decimal("100")
    assert shared_space_discount_for_line(eligible, ShipmentBatch.MODE_SEA, Decimal("600000")) == Decimal("600000.00")
    # Air discounts are limited to volumetric freight; packing remains excluded.
    assert shared_space_discount_for_line(eligible, ShipmentBatch.MODE_AIR, Decimal("3000")) == Decimal("15000.00")

def test_shared_space_discount_never_creates_a_negative_credit_from_invalid_negative_volume():
    item = SimpleNamespace(
        shared_space_eligible=True, shared_space_discount_percent=Decimal("100"),
        line_cbm=Decimal("-1"), line_volumetric_kg=Decimal("-5"),
    )
    assert shared_space_discount_for_line(item, ShipmentBatch.MODE_SEA, Decimal("600000")) == Decimal("0.00")


class ShippingBatchTestConfig:
    SECRET_KEY = "shipping-batch-test-secret"
    SQLALCHEMY_DATABASE_URI = "sqlite:///:memory:"
    SQLALCHEMY_TRACK_MODIFICATIONS = False
    TESTING = True
    RATELIMIT_ENABLED = False


import pytest


@pytest.fixture
def shipping_app(monkeypatch):
    from app import create_app, db
    import app.services.shipment_batches as batches

    app = create_app(ShippingBatchTestConfig)
    monkeypatch.setattr(batches, "record_audit", lambda *args, **kwargs: None)
    with app.app_context():
        from sqlalchemy import text
        db.create_all()
        # SQLite needs an INTEGER rowid for the production BIGINT change-feed key.
        db.session.execute(text("DROP TABLE mobile_changes"))
        db.session.execute(text("""
            CREATE TABLE mobile_changes (
                sequence INTEGER PRIMARY KEY AUTOINCREMENT,
                entity_type VARCHAR(50) NOT NULL,
                entity_id VARCHAR(100) NOT NULL,
                operation VARCHAR(20) NOT NULL,
                payload JSON,
                created_at DATETIME NOT NULL
            )
        """))
        db.session.commit()
    yield app
    with app.app_context():
        db.session.remove()
        db.drop_all()


def _make_preorder_sales(app, sale_specs):
    from app import db
    from app.models import Product, Sale, SaleItem

    created = []
    with app.app_context():
        for sale_index, lines in enumerate(sale_specs, start=1):
            sale = Sale(
                order_id=f"OMB-SHIP-TEST-{sale_index}",
                customer_name=f"Customer {sale_index}",
                customer_phone=f"0801234567{sale_index}",
                customer_address="Test address",
                sale_type="preorder",
                order_status="New",
                payment_status="Pending",
                subtotal_amount=Decimal("10000"),
                total_amount=Decimal("10000"),
            )
            db.session.add(sale)
            db.session.flush()
            sale_items = []
            for line_index, (eligible, cbm, volumetric, weight) in enumerate(lines, start=1):
                product = Product(
                    name=f"Shipping product {sale_index}-{line_index}",
                    sku=f"SHIP-{sale_index}-{line_index}",
                    supplier_cost=Decimal("1000"),
                    selling_price=Decimal("5000"),
                    stock=0,
                )
                db.session.add(product)
                db.session.flush()
                item = SaleItem(
                    sale_id=sale.id,
                    product_id=product.id,
                    qty=1,
                    unit_price=Decimal("5000"),
                    supplier_cost=Decimal("1000"),
                    packing_cost=Decimal("100"),
                    line_cbm=Decimal(str(cbm)),
                    line_volumetric_kg=Decimal(str(volumetric)),
                    line_weight_kg=Decimal(str(weight)),
                    shared_space_eligible=eligible,
                )
                db.session.add(item)
                db.session.flush()
                sale_items.append(item)
            created.append((sale.id, [item.id for item in sale_items]))
        db.session.commit()
    return created


def test_batch_captures_per_item_discount_for_multiple_customers_and_ignores_ineligible_lines(shipping_app):
    from app import db
    from app.models import SaleItem
    from app.services.shipment_batches import create_batch

    sales = _make_preorder_sales(shipping_app, [
        [(True, 1, 5, 2), (False, 2, 8, 3), (True, 4, 12, 5)],
        [(True, 3, 10, 4)],
    ])
    first_sale, first_items = sales[0]
    second_sale, second_items = sales[1]

    with shipping_app.app_context():
        batch = create_batch(
            "Per-item discount batch",
            sale_ids=[first_sale, second_sale],
            shared_space_discounts={str(first_items[0]): "0", str(first_items[2]): "25", str(second_items[0]): "100"},
        )
        assert batch.status == ShipmentBatch.STATUS_IN_TRANSIT
        assert batch.sales and {sale.id for sale in batch.sales} == {first_sale, second_sale}
        first_eligible = db.session.get(SaleItem, first_items[0])
        first_ineligible = db.session.get(SaleItem, first_items[1])
        first_second_eligible = db.session.get(SaleItem, first_items[2])
        second_eligible = db.session.get(SaleItem, second_items[0])
        assert first_eligible.shared_space_discount_percent == Decimal("0")
        assert first_ineligible.shared_space_discount_percent is None
        assert first_second_eligible.shared_space_discount_percent == Decimal("25")
        assert second_eligible.shared_space_discount_percent == Decimal("100")


@pytest.mark.parametrize(
    "discounts, expected",
    [
        ({}, "every eligible product line"),
        ({"999999": "20"}, "every eligible product line"),
        ({"__ITEM__": "101"}, "between 0% and 100%"),
        ({"__ITEM__": "-1"}, "between 0% and 100%"),
        ({"__ITEM__": "NaN"}, "between 0% and 100%"),
        ({"__ITEM__": "twenty"}, "valid shared-space discount"),
    ],
)
def test_batch_rejects_missing_unknown_and_invalid_discount_values(shipping_app, discounts, expected):
    from app import db
    from app.services.shipment_batches import BatchValidationError, create_batch

    sale_id, item_ids = _make_preorder_sales(shipping_app, [[(True, 1, 5, 2)]])[0]
    payload = {key.replace("__ITEM__", str(item_ids[0])): value for key, value in discounts.items()}
    with shipping_app.app_context():
        with pytest.raises(BatchValidationError, match=expected):
            create_batch("Invalid discount batch", sale_ids=[sale_id], shared_space_discounts=payload)
        db.session.rollback()


def test_batch_rejects_discount_for_an_ineligible_or_unknown_item(shipping_app):
    from app import db
    from app.services.shipment_batches import BatchValidationError, create_batch

    sale_id, item_ids = _make_preorder_sales(shipping_app, [[(True, 1, 5, 2), (False, 2, 8, 3)]])[0]
    with shipping_app.app_context():
        with pytest.raises(BatchValidationError, match="only be supplied for eligible"):
            create_batch(
                "Unexpected discount key",
                sale_ids=[sale_id],
                shared_space_discounts={str(item_ids[0]): "20", str(item_ids[1]): "10"},
            )
        db.session.rollback()


def test_batch_manifest_cannot_be_changed_after_creation(shipping_app):
    from app import db
    from app.services.shipment_batches import BatchValidationError, create_batch, update_batch_sales

    sale_id, item_ids = _make_preorder_sales(shipping_app, [[(False, 1, 5, 2)]])[0]
    with shipping_app.app_context():
        batch = create_batch("Locked manifest", sale_ids=[sale_id])
        with pytest.raises(BatchValidationError, match="locked"):
            update_batch_sales(batch.id, add_sale_ids=[sale_id + 1])
        with pytest.raises(BatchValidationError, match="locked"):
            update_batch_sales(batch.id, remove_sale_ids=[sale_id])
        db.session.rollback()


def test_arrival_uses_saved_discount_once_and_reversal_restores_original_state(shipping_app, monkeypatch):
    from app import db
    from app.models import Sale, SaleItem
    import app.services.shipment_batches as batches

    sale_id, item_ids = _make_preorder_sales(shipping_app, [[(True, 2, 3, 1)]])[0]
    with shipping_app.app_context():
        batch = batches.create_batch(
            "Arrival discount",
            sale_ids=[sale_id],
            shared_space_discounts={str(item_ids[0]): "50"},
        )
        monkeypatch.setattr(batches, "get_volume_rate", lambda mode, day: Decimal("1000"))
        monkeypatch.setattr(batches, "get_rate_per_kg", lambda: Decimal("100"))

        arrived = batches.mark_arrived(batch.id)
        sale = db.session.get(Sale, sale_id)
        item = db.session.get(SaleItem, item_ids[0])
        assert arrived.status == ShipmentBatch.STATUS_ARRIVED
        assert item.shipping_cost_before_discount == Decimal("2100")
        assert item.shipping_discount_amount == Decimal("1000")
        assert item.actual_shipping_cost == Decimal("1100")
        assert sale.actual_shipping_cost == Decimal("1100")

        with pytest.raises(batches.BatchValidationError, match="In Transit"):
            batches.mark_arrived(batch.id)

        batches.mark_unarrived(batch.id)
        db.session.refresh(sale)
        db.session.refresh(item)
        assert batch.status == ShipmentBatch.STATUS_IN_TRANSIT
        assert sale.actual_shipping_cost is None
        assert item.actual_shipping_cost is None
        assert item.shared_space_discount_percent == Decimal("50")

        batches.mark_arrived(batch.id)
        db.session.refresh(item)
        assert item.shipping_cost_before_discount == Decimal("2100")
        assert item.shipping_discount_amount == Decimal("1000")
        assert item.actual_shipping_cost == Decimal("1100")


def test_arrival_fails_closed_when_arrival_month_rate_is_missing(shipping_app, monkeypatch):
    from app import db
    import app.services.shipment_batches as batches
    from app.services.rates import RateMissingError

    sale_id, _ = _make_preorder_sales(shipping_app, [[(False, 1, 5, 2)]])[0]
    with shipping_app.app_context():
        batch = batches.create_batch("Missing rate", sale_ids=[sale_id])
        monkeypatch.setattr(
            batches, "get_volume_rate",
            lambda mode, day: (_ for _ in ()).throw(RateMissingError("No arrival-month rate")),
        )
        with pytest.raises(batches.BatchValidationError, match="No arrival-month rate"):
            batches.mark_arrived(batch.id)
        db.session.refresh(batch)
        assert batch.status == ShipmentBatch.STATUS_IN_TRANSIT
        db.session.rollback()


def test_arrival_cannot_be_reversed_after_shipping_settlement(shipping_app, monkeypatch):
    from app import db
    from app.models import Sale
    import app.services.shipment_batches as batches

    sale_id, _ = _make_preorder_sales(shipping_app, [[(False, 1, 5, 2)]])[0]
    with shipping_app.app_context():
        batch = batches.create_batch("Settled arrival", sale_ids=[sale_id])
        monkeypatch.setattr(batches, "get_volume_rate", lambda mode, day: Decimal("1000"))
        monkeypatch.setattr(batches, "get_rate_per_kg", lambda: Decimal("100"))
        batches.mark_arrived(batch.id)
        sale = db.session.get(Sale, sale_id)
        sale.shipping_payment_settled = True
        db.session.commit()
        with pytest.raises(batches.BatchValidationError, match="settled"):
            batches.mark_unarrived(batch.id)


def test_arrival_cannot_be_reversed_after_delivery_assignment(shipping_app, monkeypatch):
    from app import db
    from app.models import Delivery, Sale
    import app.services.shipment_batches as batches

    sale_id, _ = _make_preorder_sales(shipping_app, [[(False, 1, 5, 2)]])[0]
    with shipping_app.app_context():
        batch = batches.create_batch("Delivered arrival", sale_ids=[sale_id])
        monkeypatch.setattr(batches, "get_volume_rate", lambda mode, day: Decimal("1000"))
        monkeypatch.setattr(batches, "get_rate_per_kg", lambda: Decimal("100"))
        batches.mark_arrived(batch.id)
        sale = db.session.get(Sale, sale_id)
        delivery = Delivery(method="Dispatch", status=Delivery.STATUS_PENDING)
        db.session.add(delivery)
        db.session.flush()
        sale.delivery_id = delivery.id
        db.session.commit()
        with pytest.raises(batches.BatchValidationError, match="assigned to a delivery"):
            batches.mark_unarrived(batch.id)
