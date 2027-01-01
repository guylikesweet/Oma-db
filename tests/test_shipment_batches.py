import pytest
from app.models import ShipmentBatch
from app.services import shipment_batches


def test_new_batch_requires_a_complete_sales_manifest():
    import pytest

    with pytest.raises(
        shipment_batches.BatchValidationError,
        match="Select at least one preorder sale or stock intake",
    ):
        shipment_batches.create_batch("November Sea 01", sale_ids=[])


def test_departed_batch_rejects_individual_sale_addition():
    import pytest

    with pytest.raises(
        shipment_batches.BatchValidationError,
        match="locked when the batch is created",
    ):
        shipment_batches.add_sale_to_batch(7, 12)


def test_departed_batch_rejects_bulk_manifest_changes():
    import pytest

    with pytest.raises(
        shipment_batches.BatchValidationError,
        match="locked when the batch is created",
    ):
        shipment_batches.update_batch_sales(7, add_sale_ids=[12])

    with pytest.raises(
        shipment_batches.BatchValidationError,
        match="locked when the batch is created",
    ):
        shipment_batches.update_batch_sales(7, remove_sale_ids=[12])


def test_departed_batch_rejects_removing_an_assigned_sale():
    import pytest

    with pytest.raises(
        shipment_batches.BatchValidationError,
        match="locked when the batch is created",
    ):
        shipment_batches.remove_sale_from_batch(12)


@pytest.mark.parametrize("value", ["0", "10", "15.5", "40"])
def test_shared_space_discount_accepts_only_configured_range_endpoints_and_values(value):
    from decimal import Decimal
    assert shipment_batches.validate_shared_space_discount_percent(value) == Decimal(value)


@pytest.mark.parametrize("value", ["-0.01", "0.01", "9.99", "40.01", "100", "NaN", "Infinity", "-Infinity", "not-a-number"])
def test_shared_space_discount_rejects_values_outside_range_or_non_finite(value):
    import pytest
    with pytest.raises(shipment_batches.BatchValidationError, match="0% or between 10% and 40%"):
        shipment_batches.validate_shared_space_discount_percent(value)


def test_batch_creation_persists_shared_space_approval_snapshot_per_sale_item():
    from datetime import date
    from decimal import Decimal

    from app import create_app, db
    from app.models import Sale, SaleItem, User

    class TestConfig:
        SECRET_KEY = "shipment-approval-test-secret"
        SQLALCHEMY_DATABASE_URI = "sqlite:///:memory:"
        SQLALCHEMY_TRACK_MODIFICATIONS = False
        TESTING = True

    app = create_app(TestConfig)
    with app.app_context():
        db.create_all()
        # This isolated schema does not run Alembic migrations, so install the
        # same non-login system identity that the production migration creates.
        if User.query.filter_by(username="__annie__").first() is None:
            db.session.add(User(
                username="__annie__",
                password_hash="!system-account-disabled!",
                is_active=False,
                role=User.ROLE_STAFF,
                is_primary_admin=False,
                is_system=True,
            ))
            db.session.flush()
        # Avoid invoking the unrelated PostgreSQL-only sync sequence listener.
        db.session.info["_recording_sync_changes"] = True
        sale = Sale(
            sale_date=date(2026, 12, 1),
            customer_name="Approval snapshot customer",
            order_status="New",
            sale_type="preorder",
            subtotal_amount=Decimal("1000.00"),
            total_amount=Decimal("1000.00"),
            payment_status="Pending",
        )
        eligible = SaleItem(
            qty=1,
            product_name_snapshot="Large storage cabinet",
            shared_space_eligible=True,
            line_cbm=Decimal("0.5"),
            line_volumetric_kg=Decimal("10"),
            line_weight_kg=Decimal("12"),
        )
        no_discount = SaleItem(
            qty=1,
            product_name_snapshot="Small inserted accessory",
            shared_space_eligible=True,
            line_cbm=Decimal("0.01"),
            line_volumetric_kg=Decimal("0.2"),
            line_weight_kg=Decimal("0.3"),
        )
        sale.items.extend([eligible, no_discount])
        db.session.add(sale)
        db.session.commit()

        batch = shipment_batches.create_batch(
            "Approval snapshot batch",
            sale_ids=[sale.id],
            shared_space_discounts={
                str(eligible.id): "20",
                str(no_discount.id): "0",
            },
            shared_space_usable_space={
                str(eligible.id): "25",
                str(no_discount.id): "0",
            },
            shared_space_discount_reasons={
                str(eligible.id): "Approved after packed-space measurement.",
                str(no_discount.id): "",
            },
            commit=False,
        )
        db.session.commit()

        persisted = SaleItem.query.filter_by(id=eligible.id).one()
        persisted_no_discount = SaleItem.query.filter_by(id=no_discount.id).one()
        assert batch.id is not None
        assert persisted.shared_space_discount_percent == Decimal("20.00")
        assert persisted.shared_space_usable_space_percent == Decimal("25.00")
        assert persisted.shared_space_discount_reason == "Approved after packed-space measurement."
        assert persisted_no_discount.shared_space_discount_percent == Decimal("0.00")
        assert persisted_no_discount.shared_space_usable_space_percent is None
        assert persisted_no_discount.shared_space_discount_reason is None


def test_mixed_batch_charges_stock_cbm_only_and_preorders_cbm_plus_packing(monkeypatch):
    from datetime import date
    from decimal import Decimal

    from app import create_app, db
    from app.models import (
        User, Product, Sale, SaleItem, InventoryLot, StockPurchaseItem,
    )
    from app.services import stock_costing
    from app.services.stock_costing import create_stock_purchase, receive_stock, mark_stock_sale_ready

    class TestConfig:
        SECRET_KEY = "unified-shipping-batch-test"
        SQLALCHEMY_DATABASE_URI = "sqlite:///:memory:"
        SQLALCHEMY_TRACK_MODIFICATIONS = False
        TESTING = True

    app = create_app(TestConfig)
    monkeypatch.setattr(stock_costing, "get_rate_for_month", lambda _date: Decimal("600000"))
    monkeypatch.setattr(stock_costing, "get_rate_per_kg", lambda: Decimal("1115"))
    monkeypatch.setattr(shipment_batches, "get_rate_for_month", lambda _date: Decimal("600000"))
    monkeypatch.setattr(shipment_batches, "get_volume_rate", lambda _mode, _date: Decimal("600000"))
    monkeypatch.setattr(shipment_batches, "get_rate_per_kg", lambda: Decimal("1115"))

    with app.app_context():
        db.create_all()
        db.session.info["_recording_sync_changes"] = True
        user = User(
            username="unified-shipping-admin",
            password_hash="x",
            role="admin",
        )
        product = Product(
            name="Unified shipment stock",
            stock=0,
            actual_weight_kg=Decimal("1.5"),
            length_cm=Decimal("100"),
            width_cm=Decimal("100"),
            height_cm=Decimal("100"),
        )
        db.session.add_all([user, product])
        db.session.commit()

        purchase = create_stock_purchase({
            "supplier_name": "Supplier A",
            "currency": "NGN",
            "exchange_rate": 1,
            "items": [{
                "product_id": product.id,
                "quantity_ordered": 2,
                "supplier_unit_cost": 1000,
                "shipping_method": "sea",
                "shipping_weight_kg": "1.5",
                "shipping_cbm": "0.2",
            }],
        }, user.id)
        stock_item = purchase.items[0]
        assert stock_item.shipping_cost_total == Decimal("3345.00")
        assert stock_item.batch_freight_pending is True
        receipt = receive_stock(purchase, {
            "purchase_item_id": stock_item.id,
            "quantity_received": 2,
        }, user.id)
        mark_stock_sale_ready(purchase, receipt.id, {"quantity": 2}, user.id)
        db.session.flush()
        lot = InventoryLot.query.filter_by(purchase_id=purchase.id).one()
        assert lot.shipping_cost_total == Decimal("3345.00")

        from app.services.sales import create_sale, SALE_TYPE_STOCK
        stock_sale = create_sale(
            "Local stock customer", "08000000001", "", "", "Paid", "",
            [{"product_id": product.id, "qty": 1, "unit_price": Decimal("5000")}],
            sale_type=SALE_TYPE_STOCK,
        )
        assert stock_sale.items[0].unit_cost == Decimal("2672.50")

        sale = Sale(
            sale_date=date(2027, 1, 1),
            customer_name="Preorder customer",
            order_status="New",
            sale_type="preorder",
            subtotal_amount=Decimal("1000.00"),
            total_amount=Decimal("1000.00"),
            payment_status="Pending",
        )
        sale.items.append(SaleItem(
            qty=1,
            product_name_snapshot="Preorder cabinet",
            unit_cost=Decimal("500.00"),
            unit_price=Decimal("1000.00"),
            line_cbm=Decimal("0.1"),
            line_weight_kg=Decimal("2"),
        ))
        db.session.add(sale)
        db.session.commit()

        batch = shipment_batches.create_batch(
            "Mixed stock and preorder",
            sale_ids=[sale.id],
            purchase_ids=[purchase.id],
            commit=False,
        )
        db.session.flush()
        assert purchase.shipment_batch_id == batch.id
        assert sale.batch_id == batch.id
        assert batch.stock_purchases == [purchase]

        shipment_batches.mark_arrived(batch.id, commit=False)
        db.session.flush()

        # Stock: intake packing weight was already paid; batch arrival adds
        # CBM x NGN/CBM only, with no second weight charge.
        assert stock_item.batch_freight_cost_total == Decimal("240000.00")
        assert stock_item.batch_freight_pending is False
        assert lot.shipping_cost_total == Decimal("243345.00")
        assert lot.unit_cost == Decimal("122672.50")
        # A FIFO stock sale made before the freight invoice was locked receives
        # the new per-unit landed-cost delta, and its profit is reconciled.
        assert stock_sale.items[0].unit_cost == Decimal("122672.50")
        assert stock_sale.profit == Decimal("5000.00") - Decimal("122672.50")

        # Preorder: the existing sea formula remains CBM plus packing weight.
        preorder_item = sale.items[0]
        assert preorder_item.shipping_cost_before_discount == Decimal("62230.00")
        assert preorder_item.actual_shipping_cost == Decimal("62230.00")
        assert sale.actual_shipping_volume_cost == Decimal("60000.00")
        assert sale.actual_shipping_weight_cost == Decimal("2230.00")

        shipment_batches.mark_unarrived(batch.id, user_id=user.id, commit=False)
        db.session.flush()
        assert stock_item.batch_freight_pending is True
        assert stock_item.batch_freight_cost_total == Decimal("0")
        assert lot.shipping_cost_total == Decimal("3345.00")
        assert stock_sale.items[0].unit_cost == Decimal("2672.50")
        assert sale.actual_shipping_cost is None

        # A stock-only batch must not depend on a preorder packing-weight
        # tariff being configured: stock packing weight was paid at intake.
        stock_only_purchase = create_stock_purchase({
            "supplier_name": "Supplier B",
            "currency": "NGN",
            "exchange_rate": 1,
            "items": [{
                "product_id": product.id,
                "quantity_ordered": 1,
                "supplier_unit_cost": 1000,
                "shipping_method": "sea",
                "shipping_weight_kg": "1.5",
                "shipping_cbm": "0.1",
            }],
        }, user.id)
        stock_only_receipt = receive_stock(stock_only_purchase, {
            "purchase_item_id": stock_only_purchase.items[0].id,
            "quantity_received": 1,
        }, user.id)
        mark_stock_sale_ready(
            stock_only_purchase, stock_only_receipt.id, {"quantity": 1}, user.id,
        )
        stock_only_batch = shipment_batches.create_batch(
            "Stock only arrival",
            purchase_ids=[stock_only_purchase.id],
            commit=False,
        )
        monkeypatch.setattr(
            shipment_batches,
            "get_rate_per_kg",
            lambda: (_ for _ in ()).throw(AssertionError(
                "stock-only arrival must not look up preorder packing-weight rate"
            )),
        )
        shipment_batches.mark_arrived(stock_only_batch.id, commit=False)
        assert stock_only_purchase.items[0].batch_freight_pending is False
        assert stock_only_purchase.items[0].batch_freight_cost_total == Decimal("60000.00")

        db.session.rollback()
        db.drop_all()


def test_air_batch_allocates_stock_freight_by_true_weight_only(monkeypatch):
    from decimal import Decimal

    from app import create_app, db
    from app.models import User, Product, ShipmentBatch
    from app.services import stock_costing
    from app.services.stock_costing import create_stock_purchase

    class TestConfig:
        SECRET_KEY = "air-stock-freight-test"
        SQLALCHEMY_DATABASE_URI = "sqlite:///:memory:"
        SQLALCHEMY_TRACK_MODIFICATIONS = False
        TESTING = True

    app = create_app(TestConfig)
    monkeypatch.setattr(
        stock_costing, "get_rate_per_kg",
        lambda: (_ for _ in ()).throw(AssertionError(
            "Air stock freight must not charge or look up Sea packing weight"
        )),
    )
    monkeypatch.setattr(
        shipment_batches, "get_volume_rate",
        lambda mode, _date: (
            Decimal("2500") if mode == ShipmentBatch.MODE_AIR
            else Decimal("3500")
        ),
    )

    with app.app_context():
        db.create_all()
        db.session.info["_recording_sync_changes"] = True
        user = User(username="air-freight-admin", password_hash="x", role="admin")
        product = Product(name="Air stock item", stock=0, actual_weight_kg=Decimal("2"))
        db.session.add_all([user, product])
        db.session.commit()

        purchase = create_stock_purchase({
            "supplier_name": "Air supplier",
            "currency": "NGN",
            "exchange_rate": 1,
            "items": [{
                "product_id": product.id,
                "quantity_ordered": 3,
                "supplier_unit_cost": 1000,
                "shipping_method": "normal",
                "shipping_weight_kg": "2",
                "shipping_cbm": "0",
            }],
        }, user.id)
        item = purchase.items[0]
        assert item.shipping_weight_kg == Decimal("6.000")
        assert item.shipping_cbm == Decimal("0")
        assert item.shipping_cost_total == Decimal("0.00")
        assert item.batch_freight_pending is True

        batch = shipment_batches.create_batch(
            "Normal air stock intake",
            transport_mode=ShipmentBatch.MODE_AIR,
            purchase_ids=[purchase.id],
            commit=False,
        )
        shipment_batches.mark_arrived(batch.id, commit=False)
        db.session.flush()

        # Air uses total true kg x the monthly Air NGN/kg rate.
        assert item.batch_freight_rate == Decimal("2500")
        assert item.batch_freight_cost_total == Decimal("15000.00")
        assert item.batch_freight_pending is False

        shipment_batches.mark_unarrived(batch.id, user_id=user.id, commit=False)
        db.session.flush()
        assert item.batch_freight_cost_total == Decimal("0")
        assert item.batch_freight_pending is True

        db.session.rollback()
        db.drop_all()
