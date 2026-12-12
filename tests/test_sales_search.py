import hashlib
from decimal import Decimal

from app import create_app, db
from app.models import Product, Sale, SaleItem, User


class SalesSearchConfig:
    SECRET_KEY = "sales-search-test-secret"
    SQLALCHEMY_DATABASE_URI = "sqlite:///:memory:"
    SQLALCHEMY_TRACK_MODIFICATIONS = False
    TESTING = True
    PROPAGATE_EXCEPTIONS = False


def test_sales_search_filters_before_pagination_and_deduplicates_joined_items():
    app = create_app(SalesSearchConfig)
    raw_token = "sales-search-test-token"
    with app.app_context():
        db.create_all()
        # Use Core inserts so the production ORM change-feed listeners do not
        # depend on PostgreSQL BIGSERIAL behavior in this SQLite unit test.
        db.session.execute(User.__table__.insert().values(
            username="search-tester",
            password_hash="test-hash",
            api_token=hashlib.sha256(raw_token.encode()).hexdigest(),
            role=User.ROLE_STAFF,
            is_active=True,
        ))
        needle_a = db.session.execute(Product.__table__.insert().values(
            name="Needlepoint Tote", sku="NEEDLE-A", stock=5
        ).returning(Product.id)).scalar_one()
        needle_b = db.session.execute(Product.__table__.insert().values(
            name="Needlepoint Pouch", sku="NEEDLE-B", stock=5
        ).returning(Product.id)).scalar_one()
        ordinary = db.session.execute(Product.__table__.insert().values(
            name="Plain Shirt", sku="PLAIN-1", stock=5
        ).returning(Product.id)).scalar_one()

        matching = db.session.execute(Sale.__table__.insert().values(
            order_id="OMB-NEEDLE",
            customer_name="Ada",
            customer_phone="08012345678",
            customer_address="Needlepoint Road",
            customer_city="Ado",
            customer_state="Ekiti",
            subtotal_amount=Decimal("3000"),
            total_amount=Decimal("3000"),
            payment_status="Pending",
            sale_type="preorder",
        ).returning(Sale.id)).scalar_one()
        ordinary_one = db.session.execute(Sale.__table__.insert().values(
            order_id="OMB-PLAIN-1", customer_name="Bola",
            subtotal_amount=Decimal("1000"), total_amount=Decimal("1000"),
            payment_status="Paid", sale_type="preorder",
        ).returning(Sale.id)).scalar_one()
        ordinary_two = db.session.execute(Sale.__table__.insert().values(
            order_id="OMB-PLAIN-2", customer_name="Chika",
            subtotal_amount=Decimal("1000"), total_amount=Decimal("1000"),
            payment_status="Paid", sale_type="preorder",
        ).returning(Sale.id)).scalar_one()

        db.session.execute(SaleItem.__table__.insert(), [
            {"sale_id": matching, "product_id": needle_a, "qty": 1, "unit_price": Decimal("1000")},
            {"sale_id": matching, "product_id": needle_b, "qty": 1, "unit_price": Decimal("2000")},
            {"sale_id": ordinary_one, "product_id": ordinary, "qty": 1, "unit_price": Decimal("1000")},
            {"sale_id": ordinary_two, "product_id": ordinary, "qty": 1, "unit_price": Decimal("1000")},
        ])
        db.session.commit()


    client = app.test_client()
    headers = {"Authorization": f"Bearer {raw_token}"}
    response = client.get("/api/v1/sales?limit=1&offset=0&q=Needlepoint", headers=headers)
    assert response.status_code == 200
    rows = response.get_json()
    assert len(rows) == 1
    assert rows[0]["order_id"] == "OMB-NEEDLE"

    address_response = client.get(
        "/api/v1/sales?limit=10&offset=0&q=Needlepoint%20Road",
        headers=headers,
    )
    assert address_response.status_code == 200
    assert [row["order_id"] for row in address_response.get_json()] == ["OMB-NEEDLE"]
