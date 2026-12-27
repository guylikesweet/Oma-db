import hashlib
from decimal import Decimal

from sqlalchemy import text

from app import create_app, db
from app.models import Product, Sale, SaleItem
from app.services.sales import item_volumetric_kg, item_weight_kg


class TestConfig:
    SECRET_KEY = "custom-preorder-test-secret"
    SQLALCHEMY_DATABASE_URI = "sqlite:///:memory:"
    SQLALCHEMY_TRACK_MODIFICATIONS = False
    SESSION_COOKIE_SECURE = False
    TESTING = True


def _client():
    app = create_app(TestConfig)
    with app.app_context():
        db.create_all()
        token = "custom-preorder-token"
        db.session.execute(text("""
            INSERT INTO users (username, password_hash, api_token, role, is_active)
            VALUES ('custom-preorder-user', 'not-used', :token, 'staff', true)
        """), {"token": hashlib.sha256(token.encode()).hexdigest()})
        db.session.execute(text("""
            INSERT INTO users (username, password_hash, role, is_active, is_system)
            VALUES ('Annie', 'not-used', 'staff', true, true)
        """))
        db.session.add(Product(
            name="Catalogue item", sku="CAT-1", cost=Decimal("900"),
            supplier_cost=Decimal("700"), selling_price=Decimal("1500"),
            length_cm=Decimal("10"), width_cm=Decimal("10"),
            height_cm=Decimal("10"), actual_weight_kg=Decimal("1"), stock=5,
        ))
        db.session.commit()
    return app, app.test_client(), {"Authorization": "Bearer custom-preorder-token"}


def test_custom_preorder_can_be_mixed_with_catalogue_item_and_keeps_snapshot():
    app, client, headers = _client()
    with app.app_context():
        product_id = Product.query.filter_by(sku="CAT-1").one().id

    response = client.post("/api/v1/sales", headers=headers, json={
        "operation_id": "custom-preorder-op-001",
        "sale_type": "preorder",
        "customer_name": "Test Customer",
        "payment_status": "Pay Small Small",
        "items": [
            {"product_id": product_id, "qty": 1, "unit_price": "1500"},
            {
                "qty": 2, "unit_price": "3500",
                "custom_product_name": "Handmade storage cabinet",
                "custom_product_description": "Walnut finish, two drawers",
                "custom_supplier_cost": "2000",
                "custom_length_cm": "100", "custom_width_cm": "50",
                "custom_height_cm": "40", "custom_actual_weight_kg": "12.5",
            },
        ],
    })
    assert response.status_code == 201, response.get_json()
    data = response.get_json()
    custom = next(item for item in data["items"] if item["product_id"] is None)
    assert custom["product_name"] == "Handmade storage cabinet"
    assert custom["product_description"] == "Walnut finish, two drawers"
    assert custom["length_cm"] == 100
    assert custom["width_cm"] == 50
    assert custom["height_cm"] == 40
    assert custom["actual_weight_kg"] == 12.5
    assert custom["line_cbm"] == 0.4
    assert custom["line_volumetric_kg"] == 80.0
    search_response = client.get("/api/v1/sales?q=Handmade%20storage%20cabinet", headers=headers)
    assert search_response.status_code == 200
    assert any(row["order_id"] == data["order_id"] for row in search_response.get_json())
    with app.app_context():
        sale = Sale.query.filter_by(order_id=data["order_id"]).one()
        custom_row = next(item for item in sale.items if item.product_id is None)
        assert custom_row.supplier_cost == Decimal("2000")
        assert custom_row.unit_cost == Decimal("2000")
        assert custom_row.product_name_snapshot == "Handmade storage cabinet"
        assert Product.query.count() == 1


def test_custom_items_are_rejected_for_stock_sales():
    app, client, headers = _client()
    response = client.post("/api/v1/sales", headers=headers, json={
        "operation_id": "custom-stock-op-001",
        "sale_type": "stock",
        "customer_name": "Test Customer",
        "items": [{
            "qty": 1, "unit_price": "3500",
            "custom_product_name": "Custom item",
            "custom_supplier_cost": "2000",
            "custom_length_cm": "10", "custom_width_cm": "10",
            "custom_height_cm": "10", "custom_actual_weight_kg": "1",
        }],
    })
    assert response.status_code == 400
    assert "only allowed on preorder" in response.get_json()["error"]


def test_custom_snapshot_weight_helpers_do_not_require_catalogue_product():
    item = SaleItem(
        product_id=None, qty=2,
        length_cm_snapshot=Decimal("50"),
        width_cm_snapshot=Decimal("40"),
        height_cm_snapshot=Decimal("30"),
        actual_weight_kg_snapshot=Decimal("7.5"),
    )
    assert item_volumetric_kg(item) == Decimal("24")
    assert item_weight_kg(item) == Decimal("15")
