import hashlib

from sqlalchemy import text

from app import create_app, db


class TestConfig:
    SECRET_KEY = "permission-test-secret"
    SQLALCHEMY_DATABASE_URI = "sqlite:///:memory:"
    SQLALCHEMY_TRACK_MODIFICATIONS = False
    TESTING = True


def _staff_client():
    app = create_app(TestConfig)
    with app.app_context():
        db.create_all()
        token = "staff-permission-test-token"
        db.session.execute(text("""
            INSERT INTO users (username, password_hash, api_token, role, is_active)
            VALUES ('permission-staff', 'unused', :token_hash, 'staff', TRUE)
        """), {"token_hash": hashlib.sha256(token.encode()).hexdigest()})
        db.session.commit()
    return app.test_client(), {"Authorization": "Bearer staff-permission-test-token"}


def test_staff_cannot_access_admin_only_api_mutations():
    client, headers = _staff_client()
    admin_only_requests = [
        ("POST", "/api/v1/monthly-shipping-rates", {}),
        ("PATCH", "/api/v1/monthly-shipping-rates/1", {}),
        ("POST", "/api/v1/monthly-air-rates", {}),
        ("PATCH", "/api/v1/monthly-air-rates/1", {}),
        ("POST", "/api/v1/courier-rates", {}),
        ("PATCH", "/api/v1/courier-rates/1", {}),
        ("GET", "/api/v1/users", {}),
        ("GET", "/api/v1/audit", {}),
        ("GET", "/api/v1/annie/private-chat", {}),
        ("POST", "/api/v1/annie/private-chat", {"content": "attempt private prompt"}),
        ("POST", "/api/v1/products/cost-calculator", {"supplier_cost": 1000}),
        ("POST", "/api/v1/settings", {}),
        ("POST", "/api/v1/users", {"username": "another", "password": "long-enough-password"}),
        ("DELETE", "/api/v1/users/1", {}),
        ("POST", "/api/v1/sales/1/payments/1/void", {"reason": "Incorrect payment entry"}),
        ("POST", "/api/v1/batches/1/arrive", {"operation_id": "staff-arrival-attempt"}),
        ("POST", "/api/v1/batches/1/undo-arrival", {"operation_id": "staff-undo-arrival"}),
        ("DELETE", "/api/v1/admin/sales/1", {}),
        ("DELETE", "/api/v1/admin/batches/1", {}),
        ("POST", "/api/v1/admin/clear-test-data", {"confirmation": "not-the-confirmation"}),
    ]

    for method, path, payload in admin_only_requests:
        response = client.open(path, method=method, json=payload, headers=headers)
        assert response.status_code == 403, f"staff unexpectedly accessed {path}: {response.get_data(as_text=True)}"


def test_staff_can_access_regular_sales_api_without_admin_privileges():
    client, headers = _staff_client()

    response = client.get("/api/v1/sales", headers=headers)

    assert response.status_code == 200
    assert response.get_json() == []


def test_staff_product_response_does_not_disclose_internal_cost_or_profit():
    client, headers = _staff_client()
    with client.application.app_context():
        db.session.execute(text("""
            INSERT INTO products (name, sku, supplier_cost, cost, selling_price, stock)
            VALUES ('Confidential cost product', 'COST-PRIVATE', 4000, 6500, 10000, 5)
        """))
        db.session.commit()

    response = client.get("/api/v1/products", headers=headers)

    assert response.status_code == 200
    product = next(row for row in response.get_json() if row["sku"] == "COST-PRIVATE")
    assert product["cost"] is None
    assert product["supplier_cost"] is None
    assert product["inbound_shipping_cost"] is None
    assert product["landed_cost"] is None
    assert product["gross_profit"] is None
    assert product["gross_margin_percent"] is None
