import hashlib

from sqlalchemy import text

from app import create_app, db


class TestConfig:
    SECRET_KEY = "test-secret"
    SQLALCHEMY_DATABASE_URI = "sqlite:///:memory:"
    SQLALCHEMY_TRACK_MODIFICATIONS = False
    SESSION_COOKIE_SECURE = False
    TESTING = True


def _client_with_sales():
    app = create_app(TestConfig)
    with app.app_context():
        db.create_all()
        token = "sales-search-test-token"
        db.session.execute(text("""
            INSERT INTO users (username, password_hash, api_token, role, is_active)
            VALUES (:username, :password_hash, :api_token, :role, :is_active)
        """), {
            "username": "sales-search-user",
            "password_hash": "not-used",
            "api_token": hashlib.sha256(token.encode()).hexdigest(),
            "role": "staff",
            "is_active": True,
        })
        db.session.execute(text("""
            INSERT INTO products (name, sku, selling_price, stock)
            VALUES ('Widget Blue', 'WB-001', 1000, 10), ('Widget Red', 'WR-002', 1000, 10)
        """))
        blue_id = db.session.execute(text(
            "SELECT id FROM products WHERE name = 'Widget Blue'"
        )).scalar_one()
        red_id = db.session.execute(text(
            "SELECT id FROM products WHERE name = 'Widget Red'"
        )).scalar_one()

        rows = [
            ("Customer A", "OMB-A", [blue_id]),
            ("Customer B", "OMB-B", [blue_id, red_id]),
            ("Customer C", "OMB-C", [blue_id]),
            ("Unrelated", "OMB-D", [red_id]),
        ]
        for customer, order_id, product_ids in rows:
            result = db.session.execute(text("""
                INSERT INTO sales (
                    order_id, customer_name, customer_phone, customer_address,
                    sale_type, order_status, payment_status, subtotal_amount, total_amount
                ) VALUES (
                    :order_id, :customer_name, '08000000000', 'Test Street',
                    'preorder', 'New', 'Pending', 1000, 1000
                )
            """), {"order_id": order_id, "customer_name": customer})
            sale_id = result.lastrowid
            for product_id in product_ids:
                db.session.execute(text("""
                    INSERT INTO sale_items (sale_id, product_id, qty, unit_price)
                    VALUES (:sale_id, :product_id, 1, 1000)
                """), {"sale_id": sale_id, "product_id": product_id})
        db.session.commit()

    return app.test_client(), {"Authorization": "Bearer sales-search-test-token"}


def test_sales_search_is_applied_before_pagination_and_matches_customer_fields():
    client, headers = _client_with_sales()

    response = client.get("/api/v1/sales?limit=1&offset=1&q=Customer", headers=headers)

    assert response.status_code == 200
    rows = response.get_json()
    assert len(rows) == 1
    assert rows[0]["customer_name"] == "Customer B"


def test_sales_search_matches_product_names_without_duplicate_sales():
    client, headers = _client_with_sales()

    response = client.get("/api/v1/sales?limit=20&offset=0&q=Widget", headers=headers)

    assert response.status_code == 200
    rows = response.get_json()
    ids = [row["id"] for row in rows]
    assert len(ids) == 4
    assert len(ids) == len(set(ids))
    assert {row["customer_name"] for row in rows} == {"Customer A", "Customer B", "Customer C", "Unrelated"}


def test_sales_search_is_case_insensitive_and_supports_order_id():
    client, headers = _client_with_sales()

    response = client.get("/api/v1/sales?limit=20&offset=0&q=omb-b", headers=headers)

    assert response.status_code == 200
    rows = response.get_json()
    assert len(rows) == 1
    assert rows[0]["order_id"] == "OMB-B"

def test_sales_search_matches_product_sku():
    client, headers = _client_with_sales()

    response = client.get("/api/v1/sales?limit=20&offset=0&q=wr-002", headers=headers)

    assert response.status_code == 200
    rows = response.get_json()
    assert {row["customer_name"] for row in rows} == {"Customer B", "Unrelated"}
