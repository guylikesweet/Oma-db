from datetime import date, datetime, timedelta
from decimal import Decimal

import pytest

from app import create_app, db
from app.models import (
    User, Product, StockPurchase, StockPurchaseItem, StockPurchasePayment, MonthlyShippingRate,
    StockPurchaseExpense, StockReceipt, InventoryLot, InventoryLotConsumption, SaleItem, Sale,
)
from app.services.sales import create_sale, update_sale_status, refresh_sale_profit
from app.services.stock_costing import (
    create_stock_purchase, add_stock_purchase_item, update_stock_purchase,
    update_stock_purchase_item, delete_stock_purchase, record_stock_payment, record_stock_expense,
    receive_stock, mark_stock_sale_ready, StockCostingError,
)


class StockCostingConfig:
    TESTING = True
    SECRET_KEY = "stock-costing-test"
    SQLALCHEMY_DATABASE_URI = "sqlite://"
    SQLALCHEMY_TRACK_MODIFICATIONS = False
    WTF_CSRF_ENABLED = False
    RATELIMIT_ENABLED = False


@pytest.fixture()
def app():
    application = create_app(StockCostingConfig)
    with application.app_context():
        db.create_all()
        yield application
        db.session.remove()
        db.drop_all()





def test_stock_intake_freezes_sea_normal_and_express_shipping_per_lot(app, monkeypatch):
    from app.services import stock_costing

    monkeypatch.setattr(stock_costing, "get_rate_for_month", lambda _date: Decimal("600000"))
    monkeypatch.setattr(stock_costing, "get_rate_per_kg", lambda: Decimal("1115"))
    monkeypatch.setattr(
        stock_costing, "get_air_rate_for_month",
        lambda _date, rate_type="normal": Decimal("5000") if rate_type == "express" else Decimal("3000"),
    )

    with app.app_context():
        user = User(username="shipping-lot-admin", password_hash="x", role="admin")
        product = Product(
            name="Mixed freight product", stock=0, cost=0,
            length_cm=Decimal("100"), width_cm=Decimal("100"), height_cm=Decimal("100"),
            actual_weight_kg=Decimal("10"), target_margin_percent=Decimal("20"),
        )
        db.session.add_all([user, product])
        db.session.commit()

        # Packing weight is paid at intake. All stock CBM freight is
        # deferred to the unified shipment batch and must not be pre-charged.
        expected = {
            "sea": (Decimal("11150.00"), Decimal("12150.00")),
            "normal": (Decimal("0.00"), Decimal("1000.00")),
            "express": (Decimal("0.00"), Decimal("1000.00")),
        }
        lots = {}
        purchases = {}
        for method, (shipping_cost, unit_cost) in expected.items():
            purchase = create_stock_purchase({
                "supplier_name": "Supplier", "currency": "NGN", "exchange_rate": 1,
                "items": [{
                    "product_id": product.id, "quantity_ordered": 1,
                    "supplier_unit_cost": 1000, "shipping_method": method,
                }],
            }, user.id)
            item = purchase.items[0]
            assert item.shipping_cost_total == shipping_cost
            assert item.batch_freight_pending is True
            assert item.batch_freight_cost_total == Decimal("0")
            receipt = receive_stock(purchase, {
                "purchase_item_id": item.id, "quantity_received": 1,
            }, user.id)
            mark_stock_sale_ready(purchase, receipt.id, {"quantity": 1}, user.id)
            db.session.commit()
            lot = InventoryLot.query.filter_by(purchase_id=purchase.id).one()
            assert lot.shipping_cost_total == shipping_cost
            assert lot.unit_cost == unit_cost
            lots[method] = lot
            purchases[method] = purchase

        # A later rate change must not recalculate a saved intake snapshot.
        monkeypatch.setattr(stock_costing, "get_rate_for_month", lambda _date: Decimal("999999"))
        monkeypatch.setattr(stock_costing, "get_air_rate_for_month", lambda _date, rate_type="normal": Decimal("999999"))
        stock_costing._refresh_purchase_costs(purchases["sea"])
        db.session.flush()
        assert lots["sea"].shipping_cost_total == expected["sea"][0]
        assert lots["sea"].unit_cost == expected["sea"][1]

        assert lots["sea"].unit_cost > lots["normal"].unit_cost
        assert lots["express"].unit_cost == lots["normal"].unit_cost
        # Catalogue pricing is a weighted average of remaining lots, while each
        # lot retains its own authoritative cost and its own shipping method.
        expected_average = (
            expected["sea"][1] + expected["normal"][1] + expected["express"][1]
        ) / Decimal("3")
        assert product.cost == expected_average.quantize(Decimal("0.01"))
        assert product.selling_price == (
            product.cost / Decimal("0.8")
        ).quantize(Decimal("0.01"))


def test_mixed_legacy_and_new_lots_do_not_compound_catalogue_cost(app, monkeypatch):
    from app.services import stock_costing

    monkeypatch.setattr(stock_costing, "get_air_rate_for_month", lambda _date, rate_type="normal": Decimal("200"))

    with app.app_context():
        user = User(username="legacy-cost-admin", password_hash="x", role="admin")
        product = Product(
            name="Legacy mixed stock", stock=5, cost=Decimal("100"),
            supplier_cost=Decimal("80"), inbound_shipping_cost=Decimal("20"),
            actual_weight_kg=Decimal("1"), length_cm=Decimal("10"),
            width_cm=Decimal("10"), height_cm=Decimal("10"),
            target_margin_percent=Decimal("20"),
        )
        db.session.add_all([user, product])
        db.session.commit()

        purchase = create_stock_purchase({
            "supplier_name": "Supplier", "currency": "NGN", "exchange_rate": 1,
            "items": [{
                "product_id": product.id, "quantity_ordered": 5,
                "supplier_unit_cost": 100, "shipping_method": "normal",
            }],
        }, user.id)
        item = purchase.items[0]
        receipt = receive_stock(purchase, {
            "purchase_item_id": item.id, "quantity_received": 5,
        }, user.id)
        mark_stock_sale_ready(purchase, receipt.id, {"quantity": 5}, user.id)
        db.session.commit()

        assert product.cost == Decimal("100.00")
        assert product.supplier_cost == Decimal("90.00")
        assert product.inbound_shipping_cost == Decimal("10.00")
        assert product.selling_price == Decimal("125.00")
        assert product.legacy_cost_snapshot == Decimal("100.00")

        # Payment/expense refreshes must reuse the original legacy baseline.
        stock_costing._refresh_purchase_costs(purchase)
        db.session.commit()
        assert product.cost == Decimal("100.00")
        assert product.selling_price == Decimal("125.00")


def test_mixed_legacy_and_lot_sales_use_the_correct_cogs_per_source(app, monkeypatch):
    from app.services import sales as sales_service, stock_costing

    monkeypatch.setattr(stock_costing, "get_air_rate_for_month", lambda _date, rate_type="normal": Decimal("200"))
    monkeypatch.setattr(sales_service, "get_rate_for_month", lambda _date: Decimal("500"))
    monkeypatch.setattr(sales_service, "get_air_rate_for_month", lambda _date, rate_type="normal": Decimal("200"))
    monkeypatch.setattr(sales_service, "get_rate_per_kg", lambda: Decimal("0"))
    monkeypatch.setattr(sales_service, "record_audit", lambda *args, **kwargs: None)

    with app.app_context():
        user = User(username="mixed-cogs-admin", password_hash="x", role="admin")
        product = Product(
            name="Mixed COGS product", stock=5, cost=Decimal("100"),
            supplier_cost=Decimal("80"), inbound_shipping_cost=Decimal("20"),
            actual_weight_kg=Decimal("1"), length_cm=Decimal("10"),
            width_cm=Decimal("10"), height_cm=Decimal("10"),
            target_margin_percent=Decimal("20"),
        )
        db.session.add_all([user, product])
        db.session.commit()

        purchase = create_stock_purchase({
            "supplier_name": "Supplier", "currency": "NGN", "exchange_rate": 1,
            "items": [{
                "product_id": product.id, "quantity_ordered": 5,
                "supplier_unit_cost": 100, "shipping_method": "normal",
            }],
        }, user.id)
        receipt = receive_stock(purchase, {
            "purchase_item_id": purchase.items[0].id, "quantity_received": 5,
        }, user.id)
        mark_stock_sale_ready(purchase, receipt.id, {"quantity": 5}, user.id)
        db.session.commit()

        first = sales_service.create_sale(
            "Customer", "08000000000", "", "", "Paid", "",
            [{"product_id": product.id, "qty": 2, "unit_price": Decimal("500")}],
            sale_type=sales_service.SALE_TYPE_STOCK,
        )
        assert first.items[0].unit_cost == Decimal("100.00")
        assert product.cost == Decimal("100.00")
        assert product.legacy_cost_snapshot == Decimal("100.00")

        second = sales_service.create_sale(
            "Customer", "08000000000", "", "", "Paid", "",
            [{"product_id": product.id, "qty": 4, "unit_price": Decimal("500")}],
            sale_type=sales_service.SALE_TYPE_STOCK,
        )
        assert second.items[0].unit_cost == Decimal("100.00")
        assert product.cost == Decimal("100.00")
        assert product.legacy_cost_snapshot is None


def test_progressive_stock_purchase_and_costing(app):
    with app.app_context():
        user = User(username="stockadmin", password_hash="x", role="admin")
        product = Product(name="Test product", cost=0, supplier_cost=0, stock=0,
                          length_cm=Decimal("10"), width_cm=Decimal("10"), height_cm=Decimal("10"))
        db.session.add_all([user, product])
        db.session.commit()
        purchase = create_stock_purchase({
            "supplier_name": "Supplier",
            "currency": "CNY",
            "exchange_rate": "200",
            "capital_rate_percent": "18",
            "storage_mode": "rate",
            "items": [{"product_id": product.id, "quantity_ordered": 10,
                       "supplier_unit_cost": "20", "storage_rate_per_cbm_day": "100",
                       "storage_grace_days": 1}],
        }, user.id)
        db.session.commit()
        assert purchase.status == "in_progress"
        record_stock_payment(purchase, {"amount": "100", "currency": "CNY",
            "exchange_rate": "200", "funding_source": "business",
            "paid_at": (datetime.utcnow()-timedelta(days=10)).isoformat()}, user.id)
        db.session.commit()
        record_stock_expense(purchase, {"category": "shipping", "amount": "10",
            "currency": "CNY", "exchange_rate": "200", "funding_source": "business",
            "paid_at": (datetime.utcnow()-timedelta(days=5)).isoformat()}, user.id)
        db.session.commit()
        receipt = receive_stock(purchase, {"purchase_item_id": purchase.items[0].id,
            "quantity_received": 10, "quantity_damaged": 0,
            "arrived_at": (datetime.utcnow()-timedelta(days=3)).isoformat()}, user.id)
        db.session.commit()
        assert product.stock == 0
        mark_stock_sale_ready(purchase, receipt.id, {"quantity": 6}, user.id)
        db.session.commit()
        assert product.stock == 6
        assert purchase.status == "partially_sale_ready"
        lot = InventoryLot.query.one()
        assert lot.received_quantity == 6
        assert lot.storage_cost_total == Decimal("1.20")
        assert lot.capital_cost_total > 0
        assert lot.unit_cost > Decimal("4000")
        assert receipt.quantity_sale_ready == 6
        mark_stock_sale_ready(purchase, receipt.id, {"quantity": 4}, user.id)
        db.session.commit()
        assert product.stock == 10
        assert purchase.status == "sale_ready"
        assert InventoryLot.query.count() == 2


def test_mark_stock_intake_fully_paid_records_only_outstanding_supplier_balance(app):
    with app.app_context():
        user = User(username="full-payment-admin", password_hash="x", role="admin")
        product = Product(name="Full payment product", stock=0)
        db.session.add_all([user, product])
        db.session.commit()

        purchase = create_stock_purchase({
            "supplier_name": "Independent Supplier",
            "currency": "CNY",
            "exchange_rate": "150",
            "items": [{
                "product_id": product.id,
                "quantity_ordered": 3,
                "supplier_unit_cost": "250",
            }],
        }, user.id)
        # Existing partial payment: 100 CNY × 150 = ₦15,000.
        record_stock_payment(purchase, {
            "amount": "100",
            "currency": "CNY",
            "exchange_rate": "150",
            "funding_source": "business",
        }, user.id)
        db.session.commit()

        payment = record_stock_payment(purchase, {
            "pay_full_balance": True,
            "funding_source": "business",
            "payment_method": "bank_transfer",
        }, user.id)
        db.session.commit()

        assert payment.currency == "NGN"
        assert payment.exchange_rate == Decimal("1")
        assert payment.amount_original == Decimal("97500.00")
        assert payment.amount_ngn == Decimal("97500.00")
        assert len(purchase.payments) == 2
        summary = __import__("app.services.stock_costing", fromlist=["stock_purchase_json"]).stock_purchase_json(purchase)["cost_summary"]
        assert summary["supplier_invoice"] == 112500.0
        assert summary["supplier_paid"] == 112500.0
        assert summary["supplier_balance"] == 0.0

        with pytest.raises(StockCostingError, match="no outstanding balance"):
            record_stock_payment(purchase, {"pay_full_balance": True}, user.id)


def test_preorder_funding_is_not_part_of_stock_capital_locking(app):
    with app.app_context():
        user = User(username="stockadmin2", password_hash="x", role="admin")
        product = Product(name="Test product", cost=0, supplier_cost=0, stock=0,
                          length_cm=10, width_cm=10, height_cm=10)
        db.session.add_all([user, product])
        db.session.commit()
        purchase = create_stock_purchase({
            "supplier_name": "Supplier", "exchange_rate": 1,
            "capital_rate_percent": 20, "items": [
                {"product_id": product.id, "quantity_ordered": 1, "supplier_unit_cost": 100}
            ],
        }, user.id)
        record_stock_payment(purchase, {"amount": 100, "funding_source": "other",
            "paid_at": (datetime.utcnow()-timedelta(days=30)).isoformat()}, user.id)
        receipt = receive_stock(purchase, {"purchase_item_id": purchase.items[0].id,
            "quantity_received": 1, "arrived_at": (datetime.utcnow()-timedelta(days=10)).isoformat()}, user.id)
        mark_stock_sale_ready(purchase, receipt.id, {"quantity": 1}, user.id)
        db.session.commit()
        assert InventoryLot.query.one().capital_cost_total == Decimal("0.00")


def test_received_stock_is_not_sellable_until_marked_ready(app):
    with app.app_context():
        user = User(username="stockadmin3", password_hash="x", role="admin")
        product = Product(name="Test product", stock=0)
        db.session.add_all([user, product])
        db.session.commit()
        purchase = create_stock_purchase({"supplier_name":"Supplier","items":[
            {"product_id":product.id,"quantity_ordered":3,"supplier_unit_cost":100}
        ]}, user.id)
        receipt = receive_stock(purchase, {"purchase_item_id":purchase.items[0].id,
            "quantity_received":3}, user.id)
        db.session.commit()
        assert product.stock == 0
        with pytest.raises(StockCostingError):
            mark_stock_sale_ready(purchase, receipt.id, {"quantity":4}, user.id)


def test_stock_sale_consumes_fifo_layers_and_cancellation_restores_them(app):
    with app.app_context():
        user = User(username="fifo-user", password_hash="x", role="admin")
        annie = User(username="Annie", password_hash="x", is_system=True, is_active=False)
        product = Product(name="FIFO product", cost=Decimal("900"), supplier_cost=Decimal("900"), stock=0)
        db.session.add_all([user, annie, product])
        db.session.commit()

        for price in ("1000", "2000"):
            purchase = create_stock_purchase({
                "supplier_name": "Supplier", "currency": "NGN", "exchange_rate": 1,
                "items": [{"product_id": product.id, "quantity_ordered": 10, "supplier_unit_cost": price}],
            }, user.id)
            receipt = receive_stock(purchase, {
                "purchase_item_id": purchase.items[0].id, "quantity_received": 10,
            }, user.id)
            mark_stock_sale_ready(purchase, receipt.id, {"quantity": 10}, user.id)
            db.session.commit()

        sale = create_sale(
            customer_name="Customer", customer_phone="08000000000",
            customer_address="Lagos", customer_state="Lagos",
            payment_status="Paid", notes="", sale_type="stock",
            line_items=[{"product_id": product.id, "qty": 12, "unit_price": Decimal("5000")}],
        )
        item = sale.items[0]
        assert item.unit_cost == Decimal("1166.67")
        assert InventoryLotConsumption.query.filter_by(sale_item_id=item.id).count() == 2
        assert product.stock == 8
        lots = InventoryLot.query.order_by(InventoryLot.id).all()
        assert [lot.remaining_quantity for lot in lots] == [0, 8]

        update_sale_status(sale.id, "Cancelled")
        assert product.stock == 20
        lots = InventoryLot.query.order_by(InventoryLot.id).all()
        assert [lot.remaining_quantity for lot in lots] == [10, 10]


def test_preorder_profit_reconciles_customer_shipping_and_carrier_expense(app):
    with app.app_context():
        sale = Sale(
            sale_type="preorder",
            subtotal_amount=Decimal("100000"),
            actual_shipping_cost=Decimal("17000"),
            shipping_cost_before_discount=Decimal("20000"),
        )
        sale.items = [SaleItem(qty=1, unit_cost=Decimal("50000"), unit_price=Decimal("100000"))]
        refresh_sale_profit(sale, Decimal("20000"))
        assert sale.profit == Decimal("47000")


def test_actual_storage_invoice_is_prorated_and_stops_at_sale_ready(app):
    with app.app_context():
        user = User(username="storage-user", password_hash="x", role="admin")
        product = Product(name="Storage product", stock=0,
                          length_cm=Decimal("10"), width_cm=Decimal("10"), height_cm=Decimal("10"))
        db.session.add_all([user, product])
        db.session.commit()
        purchase = create_stock_purchase({
            "supplier_name": "Supplier", "currency": "NGN", "exchange_rate": 1,
            "storage_mode": "actual",
            "items": [{"product_id": product.id, "quantity_ordered": 10, "supplier_unit_cost": 1000}],
        }, user.id)
        record_stock_expense(purchase, {
            "category": "storage", "amount": 1000, "currency": "NGN",
            "exchange_rate": 1, "funding_source": "business",
            "service_from": "2026-01-01", "service_to": "2026-01-10",
            "paid_at": "2026-01-10T12:00:00",
        }, user.id)
        receipt = receive_stock(purchase, {
            "purchase_item_id": purchase.items[0].id, "quantity_received": 10,
            "arrived_at": "2026-01-01T09:00:00",
        }, user.id)
        mark_stock_sale_ready(purchase, receipt.id, {
            "quantity": 10, "sale_ready_at": "2026-01-06T09:00:00",
        }, user.id)
        db.session.commit()
        lot = InventoryLot.query.one()
        # Invoice covers ten calendar days; only the five days before sale-ready
        # are allocated. Storage after readiness is never charged.
        assert lot.storage_cost_total == Decimal("500.00")


def test_stock_purchase_can_be_extended_and_estimates_can_be_actualized(app):
    with app.app_context():
        user = User(username="progressive-user", password_hash="x", role="admin")
        first = Product(name="First product", stock=0)
        second = Product(name="Second product", stock=0)
        db.session.add_all([user, first, second])
        db.session.commit()
        purchase = create_stock_purchase({
            "supplier_name": "Supplier", "currency": "NGN", "exchange_rate": 1,
            "capital_rate_percent": 18,
            "items": [{"product_id": first.id, "quantity_ordered": 2, "supplier_unit_cost": 1000}],
        }, user.id)
        added = add_stock_purchase_item(purchase, {
            "product_id": second.id, "quantity_ordered": 3, "supplier_unit_cost": 2000,
        }, user.id)
        estimate = record_stock_expense(purchase, {
            "category": "shipping", "amount": 2500, "currency": "NGN",
            "exchange_rate": 1, "is_estimate": True, "description": "Freight estimate",
        }, user.id)
        assert estimate.paid_at is None
        assert estimate.is_estimate is True
        actual = record_stock_expense(purchase, {
            "category": "shipping", "amount": 3000, "currency": "NGN",
            "exchange_rate": 1, "funding_source": "business",
            "paid_at": (datetime.utcnow() - timedelta(days=4)).isoformat(),
            "actualizes_expense_id": estimate.id, "description": "Freight invoice",
        }, user.id)
        assert actual.actualizes_expense_id == estimate.id
        assert estimate.actualizes_expense_id is None
        receipt = receive_stock(purchase, {
            "purchase_item_id": added.id, "quantity_received": 3,
            "arrived_at": (datetime.utcnow() - timedelta(days=2)).isoformat(),
        }, user.id)
        mark_stock_sale_ready(purchase, receipt.id, {"quantity": 3}, user.id)
        db.session.commit()
        lots = InventoryLot.query.filter_by(product_id=second.id).all()
        assert len(lots) == 1
        assert lots[0].allocated_expense_total == Decimal("2250.00")
        assert lots[0].capital_cost_total > Decimal("0.00")
        assert len(purchase.events) >= 5
        assert {event.event_type for event in purchase.events} >= {
            "purchase_created", "item_added", "expense_estimated",
            "expense_recorded", "goods_received", "sale_ready",
        }


def test_estimated_expense_does_not_change_landed_cost(app):
    with app.app_context():
        user = User(username="estimate-only", password_hash="x", role="admin")
        product = Product(name="Estimate product", stock=0)
        db.session.add_all([user, product])
        db.session.commit()
        purchase = create_stock_purchase({
            "supplier_name": "Supplier", "currency": "NGN", "exchange_rate": 1,
            "items": [{"product_id": product.id, "quantity_ordered": 1, "supplier_unit_cost": 1000}],
        }, user.id)
        estimate = record_stock_expense(purchase, {
            "category": "clearing", "amount": 700, "currency": "NGN",
            "exchange_rate": 1, "is_estimate": True,
        }, user.id)
        receipt = receive_stock(purchase, {
            "purchase_item_id": purchase.items[0].id, "quantity_received": 1,
        }, user.id)
        mark_stock_sale_ready(purchase, receipt.id, {"quantity": 1}, user.id)
        db.session.commit()
        lot = InventoryLot.query.one()
        assert lot.allocated_expense_total == Decimal("0.00")
        assert lot.landed_cost_total == Decimal("1000.00")
        assert estimate.paid_at is None



def test_capital_locking_stops_at_sale_ready_and_uses_each_lot_cutoff(app):
    with app.app_context():
        user = User(username="capital-cutoff", password_hash="x", role="admin")
        product = Product(name="Capital cutoff product", stock=0)
        db.session.add_all([user, product])
        db.session.commit()
        purchase = create_stock_purchase({
            "supplier_name": "Supplier", "currency": "NGN", "exchange_rate": 1,
            "capital_rate_percent": 36,
            "items": [{"product_id": product.id, "quantity_ordered": 2, "supplier_unit_cost": 1000}],
        }, user.id)
        record_stock_payment(purchase, {
            "amount": 1000, "currency": "NGN", "exchange_rate": 1,
            "funding_source": "business", "paid_at": "2026-01-01T09:00:00",
        }, user.id)
        receipt = receive_stock(purchase, {
            "purchase_item_id": purchase.items[0].id, "quantity_received": 2,
            "arrived_at": "2026-01-02T09:00:00",
        }, user.id)
        mark_stock_sale_ready(purchase, receipt.id, {
            "quantity": 1, "sale_ready_at": "2026-01-11T09:00:00",
        }, user.id)
        db.session.commit()

        first_lot = InventoryLot.query.one()
        # One unit carries half of the business-funded payment. Ten days at
        # 36% annual capital rate = 4.93 NGN for this unit.
        assert first_lot.capital_cost_total == Decimal("4.93")

        # A later-funded outflow cannot restart capital locking for stock that
        # was already sale-ready.
        record_stock_payment(purchase, {
            "amount": 500, "currency": "NGN", "exchange_rate": 1,
            "funding_source": "business", "paid_at": "2026-01-20T09:00:00",
        }, user.id)
        db.session.commit()
        assert first_lot.capital_cost_total == Decimal("4.93")

        # The remaining unit becomes sale-ready later and therefore has its
        # own later cutoff, based on the same earlier payment.
        mark_stock_sale_ready(purchase, receipt.id, {
            "quantity": 1, "sale_ready_at": "2026-01-21T09:00:00",
        }, user.id)
        db.session.commit()
        lots = InventoryLot.query.order_by(InventoryLot.id).all()
        assert lots[0].capital_cost_total == Decimal("4.93")
        assert lots[1].capital_cost_total == Decimal("10.11")


def test_estimated_expense_is_not_a_capital_outflow(app):
    with app.app_context():
        user = User(username="estimate-capital", password_hash="x", role="admin")
        product = Product(name="Estimate capital product", stock=0)
        db.session.add_all([user, product])
        db.session.commit()
        purchase = create_stock_purchase({
            "supplier_name": "Supplier", "currency": "NGN", "exchange_rate": 1,
            "capital_rate_percent": 36,
            "items": [{"product_id": product.id, "quantity_ordered": 1, "supplier_unit_cost": 1000}],
        }, user.id)
        estimate = record_stock_expense(purchase, {
            "category": "shipping", "amount": 500, "currency": "NGN",
            "exchange_rate": 1, "funding_source": "business", "is_estimate": True,
        }, user.id)
        assert estimate.paid_at is None
        receipt = receive_stock(purchase, {
            "purchase_item_id": purchase.items[0].id, "quantity_received": 1,
            "arrived_at": "2026-01-02T09:00:00",
        }, user.id)
        mark_stock_sale_ready(purchase, receipt.id, {
            "quantity": 1, "sale_ready_at": "2026-01-11T09:00:00",
        }, user.id)
        db.session.commit()
        lot = InventoryLot.query.one()
        assert lot.capital_cost_total == Decimal("0.00")
        assert lot.allocated_expense_total == Decimal("0.00")



def test_stock_purchase_rejects_capital_rate_that_exceeds_database_precision(app):
    with app.app_context():
        user = User(username="stock-rate-limit", password_hash="x", role="admin")
        product = Product(name="Rate limit product", stock=0)
        db.session.add_all([user, product])
        db.session.commit()

        with pytest.raises(StockCostingError, match="Annual capital rate cannot exceed 9999.9999"):
            create_stock_purchase({
                "supplier_name": "Supplier",
                "exchange_rate": "225",
                "capital_rate_percent": "1000000",
                "items": [{
                    "product_id": product.id,
                    "quantity_ordered": 1,
                    "supplier_unit_cost": "100",
                }],
            }, user.id)

        assert StockPurchase.query.count() == 0


def test_stock_purchase_rejects_malformed_item_and_grace_values_without_value_errors(app):
    with app.app_context():
        user = User(username="stock-input-admin", password_hash="x", role="admin")
        product = Product(name="Input validation product", stock=0, cost=0)
        db.session.add_all([user, product])
        db.session.commit()

        with pytest.raises(StockCostingError, match="valid product entry"):
            create_stock_purchase({
                "supplier_name": "Supplier", "exchange_rate": 1,
                "items": [None],
            }, user.id)

        with pytest.raises(StockCostingError, match="storage grace days"):
            create_stock_purchase({
                "supplier_name": "Supplier", "exchange_rate": 1,
                "items": [{
                    "product_id": product.id, "quantity_ordered": 1,
                    "supplier_unit_cost": 100, "storage_grace_days": "not-a-number",
                }],
            }, user.id)


def test_stock_purchase_update_rejects_capital_rate_outside_database_precision(app):
    with app.app_context():
        user = User(username="stock-capital-admin", password_hash="x", role="admin")
        product = Product(name="Capital precision product", stock=0, cost=0)
        db.session.add_all([user, product])
        db.session.commit()
        purchase = create_stock_purchase({
            "supplier_name": "Supplier", "exchange_rate": 1,
            "items": [{
                "product_id": product.id, "quantity_ordered": 1,
                "supplier_unit_cost": 100,
            }],
        }, user.id)

        with pytest.raises(StockCostingError, match="(?i)annual capital rate"):
            update_stock_purchase(purchase, {"capital_rate_percent": "10000"}, user.id)


def test_stock_expense_rejects_invalid_estimate_reference_as_validation_error(app):
    with app.app_context():
        user = User(username="stock-expense-admin", password_hash="x", role="admin")
        product = Product(name="Expense validation product", stock=0, cost=0)
        db.session.add_all([user, product])
        db.session.commit()
        purchase = create_stock_purchase({
            "supplier_name": "Supplier", "exchange_rate": 1,
            "items": [{
                "product_id": product.id, "quantity_ordered": 1,
                "supplier_unit_cost": 100,
            }],
        }, user.id)

        with pytest.raises(StockCostingError, match="estimate reference"):
            record_stock_expense(purchase, {
                "category": "other", "amount": 10,
                "actualizes_expense_id": "not-an-id",
            }, user.id)


def test_monthly_shipping_rate_change_never_reprices_existing_inventory_lots(app, monkeypatch):
    import hashlib
    from app.services import stock_costing

    monkeypatch.setattr(stock_costing, "get_rate_for_month", lambda _date: Decimal("600000"))
    monkeypatch.setattr(stock_costing, "get_rate_per_kg", lambda: Decimal("1000"))

    with app.app_context():
        token = "phase3-rate-isolation-token"
        user = User(
            username="phase3-owner",
            password_hash="test-hash",
            role=User.ROLE_ADMIN,
            is_primary_admin=True,
            api_token=hashlib.sha256(token.encode()).hexdigest(),
        )
        product = Product(
            name="Phase 3 rate isolation product",
            cost=0,
            supplier_cost=0,
            length_cm=Decimal("100"),
            width_cm=Decimal("100"),
            height_cm=Decimal("50"),
            actual_weight_kg=Decimal("2"),
            stock=0,
        )
        month = datetime.now().date().replace(day=1)
        rate = MonthlyShippingRate(month=month, rate_per_cbm=Decimal("600000"))
        db.session.add_all([user, product, rate])
        db.session.commit()

        purchase = create_stock_purchase({
            "supplier_name": "Phase 3 supplier",
            "exchange_rate": "1",
            "items": [{
                "product_id": product.id,
                "quantity_ordered": 2,
                "supplier_unit_cost": "100",
                "shipping_method": "sea",
                "shipping_weight_kg": "2",
                "shipping_cbm": "0.5",
            }],
        }, user.id)
        item = purchase.items[0]
        receipt = receive_stock(
            purchase,
            {"purchase_item_id": item.id, "quantity_received": 2},
            user.id,
        )
        lot = mark_stock_sale_ready(
            purchase, receipt.id, {"quantity": 2}, user.id
        )[0]
        db.session.commit()

        snapshot = {
            "shipping_method": item.shipping_method,
            "shipping_rate": item.shipping_rate,
            "packing_rate": item.packing_rate,
            "shipping_cost_total": lot.shipping_cost_total,
            "landed_cost_total": lot.landed_cost_total,
            "unit_cost": lot.unit_cost,
            "product_cost": product.cost,
            "selling_price": product.selling_price,
        }
        response = app.test_client().patch(
            f"/api/v1/monthly-shipping-rates/{rate.id}",
            headers={"Authorization": f"Bearer {token}"},
            json={
                "operation_id": "phase3-rate-change-001",
                "rate_per_cbm": "900000",
            },
        )
        assert response.status_code == 200, response.get_json()

        db.session.expire_all()
        saved_item = db.session.get(StockPurchaseItem, item.id)
        saved_lot = db.session.get(InventoryLot, lot.id)
        saved_product = db.session.get(Product, product.id)
        assert saved_item.shipping_method == snapshot["shipping_method"]
        assert saved_item.shipping_rate == snapshot["shipping_rate"]
        assert saved_item.packing_rate == snapshot["packing_rate"]
        assert saved_lot.shipping_cost_total == snapshot["shipping_cost_total"]
        assert saved_lot.landed_cost_total == snapshot["landed_cost_total"]
        assert saved_lot.unit_cost == snapshot["unit_cost"]
        assert saved_product.cost == snapshot["product_cost"]
        assert saved_product.selling_price == snapshot["selling_price"]


def test_stock_intake_line_correction_and_safe_draft_deletion(app, monkeypatch):
    from app.services import stock_costing

    monkeypatch.setattr(stock_costing, "get_rate_per_kg", lambda: Decimal("100"))
    with app.app_context():
        user = User(username="intake-edit-admin", password_hash="x", role="admin")
        product = Product(
            name="Editable intake product",
            actual_weight_kg=Decimal("1"),
            length_cm=Decimal("10"), width_cm=Decimal("10"), height_cm=Decimal("10"),
        )
        db.session.add_all([user, product])
        db.session.commit()

        purchase = create_stock_purchase({
            "supplier_name": "Original supplier",
            "currency": "NGN",
            "exchange_rate": 1,
            "items": [{
                "product_id": product.id,
                "quantity_ordered": 2,
                "supplier_unit_cost": 100,
                "shipping_method": "sea",
                "shipping_weight_kg": 1,
                "shipping_cbm": "0.001",
            }],
        }, user.id)
        purchase_id = purchase.id
        item = purchase.items[0]
        update_stock_purchase_item(purchase, item.id, {
            "quantity_ordered": 3,
            "supplier_unit_cost": "125",
            "shipping_method": "sea",
            "shipping_weight_kg": "1.25",
            "shipping_cbm": "0.002",
        }, user.id)
        assert item.quantity_ordered == 3
        assert item.shipping_weight_kg == Decimal("3.75")
        assert item.shipping_cbm == Decimal("0.006000")
        assert item.shipping_cost_total == Decimal("375.00")

        update_stock_purchase(purchase, {"supplier_name": "Corrected supplier"}, user.id)
        assert purchase.supplier_name == "Corrected supplier"
        deleted = delete_stock_purchase(purchase, user.id)
        assert deleted["id"] == purchase_id
        assert StockPurchase.query.get(purchase_id) is None


def test_stock_intake_with_received_goods_cannot_be_edited_or_deleted(app, monkeypatch):
    from app.services import stock_costing

    monkeypatch.setattr(stock_costing, "get_rate_per_kg", lambda: Decimal("100"))
    with app.app_context():
        user = User(username="intake-lock-admin", password_hash="x", role="admin")
        product = Product(
            name="Received intake product",
            actual_weight_kg=Decimal("1"),
            length_cm=Decimal("10"), width_cm=Decimal("10"), height_cm=Decimal("10"),
        )
        db.session.add_all([user, product])
        db.session.commit()
        purchase = create_stock_purchase({
            "supplier_name": "Supplier",
            "currency": "NGN",
            "exchange_rate": 1,
            "items": [{
                "product_id": product.id,
                "quantity_ordered": 1,
                "supplier_unit_cost": 100,
                "shipping_method": "sea",
                "shipping_weight_kg": 1,
                "shipping_cbm": "0.001",
            }],
        }, user.id)
        item = purchase.items[0]
        receive_stock(purchase, {"purchase_item_id": item.id, "quantity_received": 1}, user.id)
        with pytest.raises(StockCostingError, match="locked after a receipt"):
            update_stock_purchase_item(purchase, item.id, {"quantity_ordered": 2}, user.id)
        with pytest.raises(StockCostingError, match="receipts, payments or expenses"):
            delete_stock_purchase(purchase, user.id)
