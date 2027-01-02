from decimal import Decimal

import pytest

from app import create_app, db
from app.models import User, Product, InventoryLot, PackingOrderExpenseAllocation, StockPurchaseItem
from app.services.stock_costing import create_stock_purchase, receive_stock, mark_stock_sale_ready, record_stock_payment
from app.services.packing_orders import (
    create_packing_order, record_packing_order_expense,
    mark_packing_order_packed, add_purchase_to_packing_order, remove_purchase_from_packing_order,
    packing_order_json, PackingOrderError, force_stock_intake_mode,
)


class PackingOrderConfig:
    TESTING = True
    SECRET_KEY = "packing-order-test"
    SQLALCHEMY_DATABASE_URI = "sqlite://"
    SQLALCHEMY_TRACK_MODIFICATIONS = False
    WTF_CSRF_ENABLED = False
    RATELIMIT_ENABLED = False


@pytest.fixture()
def app():
    application = create_app(PackingOrderConfig)
    with application.app_context():
        db.create_all()
        yield application
        db.session.remove()
        db.drop_all()


def _intake(user, product, supplier, quantity, weight, cbm, unit_cost=1000):
    purchase = create_stock_purchase({
        "supplier_name": supplier,
        "currency": "NGN",
        "exchange_rate": 1,
        "items": [{
            "product_id": product.id,
            "quantity_ordered": quantity,
            "supplier_unit_cost": unit_cost,
            "shipping_method": "sea",
            "shipping_weight_kg": Decimal(str(weight)) / Decimal(quantity),
            "shipping_cbm": Decimal(str(cbm)) / Decimal(quantity),
        }],
    }, user.id)
    db.session.expire(purchase, ["items"])
    receipt = receive_stock(purchase, {
        "purchase_item_id": StockPurchaseItem.query.filter_by(purchase_id=purchase.id).first().id,
        "quantity_received": quantity,
    }, user.id)
    mark_stock_sale_ready(purchase, receipt.id, {"quantity": quantity}, user.id)
    db.session.flush()
    return purchase




def test_supplier_payments_remain_independent_within_packing_order(app):
    with app.app_context():
        user = User(username="packing-independent-payment-admin", password_hash="x", role="admin")
        first = Product(name="Independent payment stock A", stock=0, actual_weight_kg=1)
        second = Product(name="Independent payment stock B", stock=0, actual_weight_kg=1)
        db.session.add_all([user, first, second])
        db.session.commit()
        p1 = _intake(user, first, "Supplier A", 2, "2", "0.2", unit_cost=1000)
        p2 = _intake(user, second, "Supplier B", 1, "1", "0.1", unit_cost=1000)
        order = create_packing_order({
            "name": "Independent supplier settlements",
            "purchase_ids": [p1.id, p2.id],
        }, user.id)

        record_stock_payment(p1, {
            "amount": "300", "currency": "NGN", "exchange_rate": "1",
            "funding_source": "business", "payment_method": "bank_transfer",
            "transaction_reference": "SUP-A-001",
        }, user.id)
        record_stock_payment(p2, {
            "amount": "100", "currency": "NGN", "exchange_rate": "1",
            "funding_source": "business", "payment_method": "cash",
            "transaction_reference": "SUP-B-001",
        }, user.id)
        db.session.flush()

        result = packing_order_json(order)
        suppliers = {row["id"]: row for row in result["purchases"]}
        assert suppliers[p1.id]["supplier_paid_ngn"] == 300.0
        assert suppliers[p1.id]["supplier_balance_ngn"] == 1700.0
        assert suppliers[p2.id]["supplier_paid_ngn"] == 100.0
        assert suppliers[p2.id]["supplier_balance_ngn"] == 900.0
        assert len(suppliers[p1.id]["payments"]) == 1
        assert len(suppliers[p2.id]["payments"]) == 1
        assert suppliers[p1.id]["payments"][0]["transaction_reference"] == "SUP-A-001"
        assert suppliers[p2.id]["payments"][0]["transaction_reference"] == "SUP-B-001"


def test_handler_can_force_outlier_intake_to_verified_majority_mode(app, monkeypatch):
    from app.services import stock_costing
    monkeypatch.setattr(stock_costing, "get_rate_for_month", lambda _date: Decimal("0"))
    monkeypatch.setattr(stock_costing, "get_rate_per_kg", lambda: Decimal("25"))

    with app.app_context():
        user = User(username="packing-mode-admin", password_hash="x", role="admin")
        products = [
            Product(name=f"Mode product {i}", stock=0, actual_weight_kg=2,
                    length_cm=100, width_cm=100, height_cm=100)
            for i in range(3)
        ]
        db.session.add_all([user, *products])
        db.session.commit()
        sea_a = _intake(user, products[0], "Sea Supplier A", 1, 2, "0.1")
        sea_b = _intake(user, products[1], "Sea Supplier B", 1, 2, "0.1")
        air_outlier = create_stock_purchase({
            "supplier_name": "Air Supplier",
            "currency": "NGN",
            "exchange_rate": 1,
            "items": [{
                "product_id": products[2].id,
                "quantity_ordered": 1,
                "supplier_unit_cost": 100,
                "shipping_method": "normal",
                "shipping_weight_kg": 2,
                "shipping_cbm": "0.1",
            }],
        }, user.id)

        with pytest.raises(PackingOrderError, match="Mixed shipment modes"):
            create_packing_order({
                "name": "Mixed modes must be corrected",
                "purchase_ids": [sea_a.id, sea_b.id, air_outlier.id],
            }, user.id)
        with pytest.raises(PackingOrderError, match="At least two other"):
            force_stock_intake_mode(air_outlier, "sea", user.id, [sea_a.id])
        force_stock_intake_mode(air_outlier, "sea", user.id, [sea_a.id, sea_b.id])
        assert {item.shipping_method for item in air_outlier.items} == {"sea"}
        assert air_outlier.items[0].batch_freight_pending is True
        assert air_outlier.items[0].shipping_cost_total == Decimal("50.00")
        order = create_packing_order({
            "name": "Corrected majority mode",
            "purchase_ids": [sea_a.id, sea_b.id, air_outlier.id],
        }, user.id)
        assert packing_order_json(order)["transport_mode"] == "sea"


def test_force_mode_preserves_sub_001kg_product_weight_and_creates_order(app, monkeypatch):
    from app.services import stock_costing
    monkeypatch.setattr(stock_costing, "get_rate_for_month", lambda _date: Decimal("0"))
    monkeypatch.setattr(stock_costing, "get_rate_per_kg", lambda: Decimal("25"))

    with app.app_context():
        user = User(username="packing-decimal-weight-admin", password_hash="x", role="admin")
        products = [
            Product(name=f"Decimal mode product {i}", stock=0,
                    actual_weight_kg=Decimal("0.007"),
                    length_cm=10, width_cm=10, height_cm=10)
            for i in range(3)
        ]
        db.session.add_all([user, *products])
        db.session.commit()

        normal_a = create_stock_purchase({
            "supplier_name": "Normal Supplier A", "currency": "NGN", "exchange_rate": 1,
            "items": [{
                "product_id": products[0].id, "quantity_ordered": 1,
                "supplier_unit_cost": 100, "shipping_method": "normal",
                "shipping_weight_kg": "0.007", "shipping_cbm": "0.001",
            }],
        }, user.id)
        normal_b = create_stock_purchase({
            "supplier_name": "Normal Supplier B", "currency": "NGN", "exchange_rate": 1,
            "items": [{
                "product_id": products[1].id, "quantity_ordered": 1,
                "supplier_unit_cost": 100, "shipping_method": "normal",
                "shipping_weight_kg": "0.007", "shipping_cbm": "0.001",
            }],
        }, user.id)
        outlier = create_stock_purchase({
            "supplier_name": "Express Supplier", "currency": "NGN", "exchange_rate": 1,
            "items": [{
                "product_id": products[2].id, "quantity_ordered": 1,
                "supplier_unit_cost": 100, "shipping_method": "express",
                "shipping_weight_kg": "0.007", "shipping_cbm": "0.001",
            }],
        }, user.id)

        # Simulate a legacy intake whose frozen weight snapshot is absent even
        # though the product master has its true 7-gram weight.
        outlier.items[0].shipping_weight_kg = Decimal("0")
        db.session.flush()

        force_stock_intake_mode(
            outlier, "normal", user.id, [normal_a.id, normal_b.id],
        )
        db.session.flush()
        assert outlier.items[0].shipping_method == "normal"
        assert outlier.items[0].shipping_weight_kg == Decimal("0.007")
        assert outlier.items[0].product.actual_weight_kg == Decimal("0.007")

        order = create_packing_order({
            "name": "Seven gram products",
            "purchase_ids": [normal_a.id, normal_b.id, outlier.id],
        }, user.id)
        assert packing_order_json(order)["transport_mode"] == "normal"
        assert len(packing_order_json(order)["purchases"]) == 3


def test_air_packing_order_expenses_allocate_by_true_weight(app, monkeypatch):
    from app.services import stock_costing
    monkeypatch.setattr(stock_costing, "get_rate_for_month", lambda _date: Decimal("0"))
    monkeypatch.setattr(stock_costing, "get_rate_per_kg", lambda: Decimal("0"))

    with app.app_context():
        user = User(username="packing-air-admin", password_hash="x", role="admin")
        products = [
            Product(name="Air heavy", stock=0, actual_weight_kg=2, length_cm=100, width_cm=100, height_cm=100),
            Product(name="Air light", stock=0, actual_weight_kg=1, length_cm=50, width_cm=100, height_cm=100),
        ]
        db.session.add_all([user, *products])
        db.session.commit()
        purchases = []
        for product, supplier, weight in zip(products, ("Air Supplier A", "Air Supplier B"), (4, 2)):
            purchases.append(create_stock_purchase({
                "supplier_name": supplier,
                "currency": "NGN",
                "exchange_rate": 1,
                "items": [{
                    "product_id": product.id,
                    "quantity_ordered": 1,
                    "supplier_unit_cost": 100,
                    "shipping_method": "normal",
                    "shipping_weight_kg": weight,
                    "shipping_cbm": "0.1",
                }],
            }, user.id))
        order = create_packing_order({
            "name": "Air true-weight allocation",
            "purchase_ids": [purchase.id for purchase in purchases],
        }, user.id)
        expense = record_packing_order_expense(order, {
            "amount_ngn": "300",
            "description": "Air consolidation handling",
            "allocation_basis": "weight",
            "funding_source": "business",
        }, user.id)
        allocations = {row.purchase_item_id: row.amount_ngn for row in expense.allocations}
        assert allocations[purchases[0].items[0].id] == Decimal("200.00")
        assert allocations[purchases[1].items[0].id] == Decimal("100.00")
        assert sum(allocations.values()) == Decimal("300.00")


def test_sea_packing_expense_allocates_by_true_weight_to_item_landed_cost(app, monkeypatch):
    from app.services import stock_costing
    monkeypatch.setattr(stock_costing, "get_rate_for_month", lambda _date: Decimal("0"))
    monkeypatch.setattr(stock_costing, "get_rate_per_kg", lambda: Decimal("0"))

    with app.app_context():
        user = User(username="packing-weight-admin", password_hash="x", role="admin")
        first = Product(name="Heavy stock", stock=0, actual_weight_kg=2,
                        length_cm=100, width_cm=100, height_cm=100)
        second = Product(name="Light stock", stock=0, actual_weight_kg=1,
                         length_cm=50, width_cm=100, height_cm=100)
        db.session.add_all([user, first, second])
        db.session.commit()

        p1 = _intake(user, first, "Supplier A", 2, 4, "0.2")
        p2 = _intake(user, second, "Supplier B", 1, 2, "0.1")
        order = create_packing_order({
            "name": "Combined cartons",
            "purchase_ids": [p1.id, p2.id],
        }, user.id)
        expense = record_packing_order_expense(order, {
            "amount_ngn": "300",
            "description": "Shared cartons and labour",
            "allocation_basis": "weight",
            "funding_source": "business",
        }, user.id)
        db.session.flush()

        allocations = {
            row.purchase_item_id: row.amount_ngn
            for row in expense.allocations
        }
        total_weight = Decimal(p1.items[0].shipping_weight_kg) + Decimal(p2.items[0].shipping_weight_kg)
        expected_first = (Decimal("300") * Decimal(p1.items[0].shipping_weight_kg) / total_weight).quantize(Decimal("0.01"))
        expected_second = Decimal("300.00") - expected_first
        assert allocations[p1.items[0].id] == expected_first
        assert allocations[p2.items[0].id] == expected_second

        lot1 = InventoryLot.query.filter_by(purchase_id=p1.id).one()
        lot2 = InventoryLot.query.filter_by(purchase_id=p2.id).one()
        assert lot1.allocated_expense_total == Decimal("200.00")
        assert lot2.allocated_expense_total == Decimal("100.00")
        assert lot1.shipping_cost_total == p1.items[0].shipping_cost_total
        assert lot2.shipping_cost_total == p2.items[0].shipping_cost_total
        assert sum(allocations.values()) == Decimal("300.00")


def test_sea_packing_expense_is_allocated_by_total_content_true_weight(app, monkeypatch):
    from app.services import stock_costing
    monkeypatch.setattr(stock_costing, "get_rate_for_month", lambda _date: Decimal("0"))
    monkeypatch.setattr(stock_costing, "get_rate_per_kg", lambda: Decimal("0"))

    with app.app_context():
        user = User(username="packing-equal-admin", password_hash="x", role="admin")
        products = [
            Product(name="A", stock=0, actual_weight_kg=1, length_cm=100, width_cm=100, height_cm=100),
            Product(name="B", stock=0, actual_weight_kg=1, length_cm=100, width_cm=100, height_cm=100),
            Product(name="C", stock=0, actual_weight_kg=1, length_cm=100, width_cm=100, height_cm=100),
        ]
        db.session.add_all([user, *products])
        db.session.commit()

        p1 = create_stock_purchase({
            "supplier_name": "Supplier A", "currency": "NGN", "exchange_rate": 1,
            "items": [
                {"product_id": products[0].id, "quantity_ordered": 1, "supplier_unit_cost": 100, "shipping_method": "sea", "shipping_weight_kg": 1, "shipping_cbm": "0.1"},
                {"product_id": products[1].id, "quantity_ordered": 1, "supplier_unit_cost": 100, "shipping_method": "sea", "shipping_weight_kg": 1, "shipping_cbm": "0.1"},
            ],
        }, user.id)
        p2 = _intake(user, products[2], "Supplier B", 1, 2, "0.2")
        for item in p1.items:
            receipt = receive_stock(p1, {"purchase_item_id": item.id, "quantity_received": 1}, user.id)
            mark_stock_sale_ready(p1, receipt.id, {"quantity": 1}, user.id)

        order = create_packing_order({"name": "Equal split", "purchase_ids": [p1.id, p2.id]}, user.id)
        expense = record_packing_order_expense(order, {
            "amount_ngn": 300, "allocation_basis": "weight",
            "description": "Shared handling", "funding_source": "business",
        }, user.id)
        db.session.flush()

        allocations = {row.purchase_item_id: row.amount_ngn for row in expense.allocations}
        assert allocations[p1.items[0].id] == Decimal("75.00")
        assert allocations[p1.items[1].id] == Decimal("75.00")
        assert allocations[p2.items[0].id] == Decimal("150.00")
        assert sum(allocations.values()) == Decimal("300.00")


def test_packed_order_is_locked_against_cost_or_membership_changes(app, monkeypatch):
    from app.services import stock_costing
    monkeypatch.setattr(stock_costing, "get_rate_for_month", lambda _date: Decimal("0"))
    monkeypatch.setattr(stock_costing, "get_rate_per_kg", lambda: Decimal("0"))

    with app.app_context():
        user = User(username="packing-lock-admin", password_hash="x", role="admin")
        products = [Product(name=f"Lock product {i}", stock=0, actual_weight_kg=1,
                            length_cm=100, width_cm=100, height_cm=100) for i in range(3)]
        db.session.add_all([user, *products])
        db.session.commit()
        p1 = _intake(user, products[0], "Supplier A", 1, 1, "0.1")
        p2 = _intake(user, products[1], "Supplier B", 1, 1, "0.1")
        p3 = _intake(user, products[2], "Supplier C", 1, 1, "0.1")
        order = create_packing_order({"name": "Locked order", "purchase_ids": [p1.id, p2.id]}, user.id)
        mark_packing_order_packed(order, user.id)
        with pytest.raises(PackingOrderError, match="locked"):
            add_purchase_to_packing_order(order, p3.id, user.id)
        with pytest.raises(PackingOrderError, match="locked"):
            record_packing_order_expense(order, {
                "amount_ngn": 100, "allocation_basis": "weight",
                "description": "Late cost",
            }, user.id)


def test_removing_intake_reverses_its_shared_cost_and_reallocates_remaining_intake(app, monkeypatch):
    from app.services import stock_costing
    monkeypatch.setattr(stock_costing, "get_rate_for_month", lambda _date: Decimal("0"))
    monkeypatch.setattr(stock_costing, "get_rate_per_kg", lambda: Decimal("0"))

    with app.app_context():
        user = User(username="packing-remove-admin", password_hash="x", role="admin")
        products = [
            Product(name="Remove A", stock=0, actual_weight_kg=1, length_cm=100, width_cm=100, height_cm=100),
            Product(name="Remove B", stock=0, actual_weight_kg=1, length_cm=100, width_cm=100, height_cm=100),
        ]
        db.session.add_all([user, *products])
        db.session.commit()
        p1 = _intake(user, products[0], "Supplier A", 1, 1, "0.1")
        p2 = _intake(user, products[1], "Supplier B", 1, 2, "0.2")
        order = create_packing_order({"name": "Editable draft", "purchase_ids": [p1.id, p2.id]}, user.id)
        record_packing_order_expense(order, {
            "amount_ngn": 300, "allocation_basis": "weight",
            "description": "Shared cartons",
        }, user.id)
        db.session.flush()
        lot1 = InventoryLot.query.filter_by(purchase_id=p1.id).one()
        lot2 = InventoryLot.query.filter_by(purchase_id=p2.id).one()
        assert lot1.allocated_expense_total == Decimal("100.00")
        assert lot2.allocated_expense_total == Decimal("200.00")

        remove_purchase_from_packing_order(order, p2.id, user.id)
        db.session.flush()
        db.session.expire(lot1, ["allocated_expense_total"])
        db.session.expire(lot2, ["allocated_expense_total"])
        assert lot1.allocated_expense_total == Decimal("300.00")
        assert lot2.allocated_expense_total == Decimal("0.00")


def test_preorder_sales_can_share_physical_packing_order_without_changing_freight_estimate(app, monkeypatch):
    from app.services import stock_costing
    from app.services import sales as sales_service
    from app.services import shipment_batches
    from app.services.sales import create_sale
    monkeypatch.setattr(stock_costing, "get_rate_for_month", lambda _date: Decimal("500000"))
    monkeypatch.setattr(stock_costing, "get_rate_per_kg", lambda: Decimal("1000"))
    monkeypatch.setattr(sales_service, "get_rate_for_month", lambda _date: Decimal("500000"))
    monkeypatch.setattr(sales_service, "get_rate_per_kg", lambda: Decimal("1000"))
    monkeypatch.setattr(shipment_batches, "get_volume_rate", lambda *_args: Decimal("100"))
    monkeypatch.setattr(shipment_batches, "get_rate_per_kg", lambda: Decimal("10"))

    with app.app_context():
        user = User(username="packing-preorder-admin", password_hash="x", role="admin")
        products = [
            Product(name="Preorder stock A", stock=0, actual_weight_kg=1, length_cm=100, width_cm=100, height_cm=100),
            Product(name="Preorder stock B", stock=0, actual_weight_kg=1, length_cm=100, width_cm=100, height_cm=100),
            Product(name="Preorder sale item", stock=0, actual_weight_kg=2, length_cm=100, width_cm=100, height_cm=100),
        ]
        db.session.add_all([user, *products])
        db.session.commit()
        p1 = _intake(user, products[0], "Supplier A", 1, 1, "0.1")
        p2 = _intake(user, products[1], "Supplier B", 1, 1, "0.1")
        sale = create_sale(
            customer_name="Preorder Customer",
            customer_phone="08000000000",
            customer_address="Lagos",
            customer_state="Lagos",
            payment_status="Paid",
            notes="",
            line_items=[{"product_id": products[2].id, "qty": 1, "unit_price": Decimal("5000")}],
            commit=False,
            sale_type="preorder",
        )
        db.session.flush()
        original_estimate = sale.estimated_shipping_sea

        order = create_packing_order({
            "name": "Mixed physical packing",
            "purchase_ids": [p1.id, p2.id],
            "sale_ids": [sale.id],
        }, user.id)
        result = packing_order_json(order)
        assert len(result["sales"]) == 1
        assert result["sales"][0]["id"] == sale.id
        assert result["sales"][0]["order_id"] == sale.order_id
        assert sale.estimated_shipping_sea == original_estimate

        # The company pays the full physical packing expense. Allocation is
        # always by true kg; stock shares enter landed cost and preorder shares
        # remain company-borne, never customer shipping.
        expense = record_packing_order_expense(order, {
            "amount_ngn": "1200",
            "description": "Mixed stock and preorder packing",
            "allocation_basis": "weight",
            "funding_source": "business",
        }, user.id)
        db.session.flush()
        rows = PackingOrderExpenseAllocation.query.filter_by(expense_id=expense.id).all()
        stock_share = sum((row.amount_ngn for row in rows if row.purchase_item_id is not None), Decimal("0"))
        preorder_share = sum((row.amount_ngn for row in rows if row.sale_item_id is not None), Decimal("0"))
        assert stock_share + preorder_share == Decimal("1200.00")
        assert preorder_share > 0
        stock_landed_share = sum(
            (InventoryLot.query.filter_by(purchase_id=purchase.id).one().allocated_expense_total for purchase in (p1, p2)),
            Decimal("0"),
        )
        assert stock_landed_share == stock_share
        assert all(row.purchase_item_id is None for row in rows if row.sale_item_id is not None)
        assert all(row.sale_item_id is None for row in rows if row.purchase_item_id is not None)
        assert sale.actual_packing_cost == Decimal("0")  # company-borne; never recovered from customer

        from app.services.packing_orders import mark_packing_order_packed
        from app.services.shipment_batches import create_batch, mark_arrived
        mark_packing_order_packed(order, user.id)
        batch = create_batch(
            "Mixed stock/preorder arrival",
            transport_mode="sea",
            packing_order_ids=[order.id],
            user=user,
            commit=False,
        )
        mark_arrived(batch.id, commit=False)
        db.session.flush()
        assert sale.actual_packing_cost == Decimal("0")
        assert sale.actual_shipping_cost == Decimal("120.00")  # 1 CBM × ₦100 + 2kg × ₦10 handler packing
        assert sale.actual_shipping_cost == sale.shipping_cost_before_discount - sale.shipping_discount_amount
        assert sale.total_amount == sale.subtotal_amount + sale.actual_shipping_cost


def test_sea_packing_expense_allocates_by_true_weight_to_item_landed_cost(app, monkeypatch):
    from app.services import stock_costing
    monkeypatch.setattr(stock_costing, "get_rate_for_month", lambda _date: Decimal("0"))
    monkeypatch.setattr(stock_costing, "get_rate_per_kg", lambda: Decimal("0"))

    with app.app_context():
        user = User(username="packing-cbm-admin", password_hash="x", role="admin")
        first = Product(name="Large volume stock", stock=0, actual_weight_kg=1,
                        length_cm=100, width_cm=100, height_cm=100)
        second = Product(name="Small volume stock", stock=0, actual_weight_kg=1,
                         length_cm=50, width_cm=100, height_cm=100)
        db.session.add_all([user, first, second])
        db.session.commit()

        p1 = _intake(user, first, "Supplier A", 1, 1, "0.2")
        p2 = _intake(user, second, "Supplier B", 1, 1, "0.1")
        order = create_packing_order({
            "name": "CBM consolidated cartons",
            "purchase_ids": [p1.id, p2.id],
        }, user.id)
        expense = record_packing_order_expense(order, {
            "amount_ngn": "300",
            "description": "Shared container handling",
            "allocation_basis": "weight",
            "funding_source": "business",
        }, user.id)
        db.session.flush()

        allocations = {
            row.purchase_item_id: row.amount_ngn
            for row in expense.allocations
        }
        assert allocations[p1.items[0].id] == Decimal("200.00")
        assert allocations[p2.items[0].id] == Decimal("100.00")
        assert sum(allocations.values()) == Decimal("300.00")

        lot1 = InventoryLot.query.filter_by(purchase_id=p1.id).one()
        lot2 = InventoryLot.query.filter_by(purchase_id=p2.id).one()
        assert lot1.allocated_expense_total == Decimal("200.00")
        assert lot2.allocated_expense_total == Decimal("100.00")


def test_mode_correction_recovers_product_weight_when_intake_snapshot_is_zero(app, monkeypatch):
    from app.services import stock_costing
    monkeypatch.setattr(stock_costing, "get_rate_for_month", lambda _date: Decimal("0"))
    monkeypatch.setattr(stock_costing, "get_rate_per_kg", lambda: Decimal("25"))

    with app.app_context():
        user = User(username="packing-mode-weight-fallback", password_hash="x", role="admin")
        products = [
            Product(name=f"Fallback product {i}", stock=0, actual_weight_kg=2,
                    length_cm=100, width_cm=100, height_cm=100)
            for i in range(3)
        ]
        db.session.add_all([user, *products])
        db.session.commit()
        sea_a = _intake(user, products[0], "Sea Supplier A", 1, 2, "0.1")
        sea_b = _intake(user, products[1], "Sea Supplier B", 1, 2, "0.1")
        outlier = create_stock_purchase({
            "supplier_name": "Air Supplier", "currency": "NGN", "exchange_rate": 1,
            "items": [{
                "product_id": products[2].id, "quantity_ordered": 1,
                "supplier_unit_cost": 100, "shipping_method": "normal",
                "shipping_weight_kg": 2, "shipping_cbm": "0.1",
            }],
        }, user.id)
        outlier.items[0].shipping_weight_kg = Decimal("0")
        db.session.flush()

        force_stock_intake_mode(outlier, "sea", user.id, [sea_a.id, sea_b.id])
        assert outlier.items[0].shipping_method == "sea"
        assert outlier.items[0].shipping_weight_kg == Decimal("2")
        assert outlier.items[0].shipping_cost_total == Decimal("50.00")
