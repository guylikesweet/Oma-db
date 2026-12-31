"""Product barcode API validation and lookup regressions."""
import hashlib
from datetime import datetime, timedelta

from werkzeug.security import generate_password_hash

from app import create_app, db
from app.models import ApiSession, Product, User


class BarcodeTestConfig:
    SECRET_KEY = "barcode-test-secret"
    SQLALCHEMY_DATABASE_URI = "sqlite:///:memory:"
    SQLALCHEMY_TRACK_MODIFICATIONS = False
    TESTING = True


def _client():
    app = create_app(BarcodeTestConfig)
    with app.app_context():
        db.create_all()
        user = User(
            username="barcode-admin",
            password_hash=generate_password_hash("password"),
            role="admin",
            is_primary_admin=True,
            is_active=True,
        )
        db.session.add(user)
        db.session.add(User(
            username="annie-barcode-test",
            password_hash=generate_password_hash("disabled"),
            role="staff",
            is_active=True,
            is_system=True,
        ))
        db.session.flush()
        token = "barcode-api-test-token"
        db.session.add(ApiSession(
            user_id=user.id,
            token_hash=hashlib.sha256(token.encode()).hexdigest(),
            device_id="barcode-test-device",
            device_name="Test",
            expires_at=datetime.utcnow() + timedelta(days=1),
            last_activity_at=datetime.utcnow(),
        ))
        db.session.commit()
    return app, app.test_client(), {"Authorization": f"Bearer {token}"}


def _product(name, barcode, sku=None):
    return {
        "name": name,
        "barcode": barcode,
        "sku": sku,
        "cost": "100",
        "supplier_cost": "100",
        "selling_price": "150",
    }


def test_create_and_list_product_with_separate_barcode_and_sku():
    app, client, headers = _client()
    created = client.post(
        "/api/v1/products",
        json=_product("Barcode item", "8901234567890", "OMA-001"),
        headers=headers,
    )
    assert created.status_code == 201, created.get_json()
    body = created.get_json()
    assert body["barcode"] == "8901234567890"
    assert body["sku"] == "OMA-001"

    found = client.get("/api/v1/products?q=8901234567890", headers=headers)
    assert found.status_code == 200
    assert [row["id"] for row in found.get_json()] == [body["id"]]

    with app.app_context():
        product = db.session.get(Product, body["id"])
        assert product.barcode == "8901234567890"
        assert product.sku == "OMA-001"


def test_barcode_is_optional_and_duplicate_is_rejected_on_create():
    _, client, headers = _client()
    without_barcode = client.post(
        "/api/v1/products",
        json=_product("No barcode item", None, "NO-BARCODE"),
        headers=headers,
    )
    assert without_barcode.status_code == 201
    first = client.post(
        "/api/v1/products",
        json=_product("First", "5012345678900"),
        headers=headers,
    )
    assert first.status_code == 201
    duplicate = client.post(
        "/api/v1/products",
        json=_product("Duplicate", "5012345678900"),
        headers=headers,
    )
    assert duplicate.status_code == 400
    assert "already assigned" in duplicate.get_json()["error"]


def test_barcode_can_be_changed_and_duplicate_is_rejected_on_update():
    _, client, headers = _client()
    first = client.post(
        "/api/v1/products",
        json=_product("First", "1111111111111"),
        headers=headers,
    ).get_json()
    second = client.post(
        "/api/v1/products",
        json=_product("Second", "2222222222222"),
        headers=headers,
    ).get_json()

    changed = client.patch(
        f"/api/v1/products/{first['id']}",
        json={"barcode": "3333333333333"},
        headers=headers,
    )
    assert changed.status_code == 200
    assert changed.get_json()["barcode"] == "3333333333333"

    duplicate = client.patch(
        f"/api/v1/products/{first['id']}",
        json={"barcode": second["barcode"]},
        headers=headers,
    )
    assert duplicate.status_code == 400
    assert "already assigned" in duplicate.get_json()["error"]

    cleared = client.patch(
        f"/api/v1/products/{first['id']}",
        json={"barcode": ""},
        headers=headers,
    )
    assert cleared.status_code == 200
    assert cleared.get_json()["barcode"] is None
