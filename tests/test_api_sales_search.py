import hashlib
from decimal import Decimal

from app import create_app, db
from app.models import Product, Sale, SaleItem, User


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
        db.session.add(User(
            username="sales-search-user",
            password_hash="not-used",
            api_token=hashlib.sha256(token.encode()).hexdigest(),
            role="staff",
        ))
        blue = Product(name="Widget Blue", selling_price=1000, stock=10)
        red = Product(name="Widget Red", selling_price=1000, stock=10)
        db.session.add_all([blue, red])
        db.session.flush()

        rows = [
            ("Customer A", "OMB-A", [blue]),
            ("Customer B", "OMB-B", [blue, red]),
            ("Customer C", "OMB-C", [blue]),
            ("Unrelated", "OMB-D", [red]),
        ]
        for customer, order_id, products in rows:
            sale = Sale(
                order_id=order_id,
                customer_name=customer,
                customer_phone="08000000000",
                customer_address="Test Street",
                sale_type="preorder",
                order_status="New",
                payment_status="Pending",
                subtotal_amount=Decimal("1000"),
                total_amount=Decimal("1000"),
                items=[
                    SaleItem(product=product, qty=1, unit_price=Decimal("1000"))
                    for product in products
                ],
            )
            db.session.add(sale)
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
    assert len(ids) == 3
    assert len(ids) == len(set(ids))
    assert {row["customer_name"] for row in rows} == {"Customer A", "Customer B", "Customer C"}


def test_sales_search_is_case_insensitive_and_supports_order_id():
    client, headers = _client_with_sales()

    response = client.get("/api/v1/sales?limit=20&offset=0&q=omb-b", headers=headers)

    assert response.status_code == 200
    rows = response.get_json()
    assert len(rows) == 1
    assert rows[0]["order_id"] == "OMB-B"
