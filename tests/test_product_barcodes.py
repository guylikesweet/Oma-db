"""Automatic SKU, supplier barcode replacement and retired-alias regressions."""
import hashlib
from datetime import datetime, timedelta

from werkzeug.security import generate_password_hash

from app import create_app, db
from app.models import ApiSession, Product, ProductIdentifier, User
from app.catalog_models import ProductCatalog, ProductCatalogItem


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


def _product(name, barcode=None, sku=None):
    return {
        "name": name,
        "barcode": barcode,
        "sku": sku,
        "cost": "100",
        "supplier_cost": "100",
        "selling_price": "150",
    }


def test_product_without_supplier_barcode_gets_unique_automatic_sku():
    app, client, headers = _client()
    first = client.post("/api/v1/products", json=_product("First"), headers=headers)
    second = client.post("/api/v1/products", json=_product("Second"), headers=headers)
    assert first.status_code == 201, first.get_json()
    assert second.status_code == 201, second.get_json()
    first_body, second_body = first.get_json(), second.get_json()
    assert first_body["sku"].startswith("OMA-")
    assert second_body["sku"].startswith("OMA-")
    assert first_body["sku"] != second_body["sku"]
    assert first_body["barcode"] is None
    with app.app_context():
        assert ProductIdentifier.query.filter_by(
            product_id=first_body["id"], status="active"
        ).one().value == first_body["sku"]


def test_supplier_barcode_replaces_generated_sku_and_old_sku_remains_searchable_alias():
    app, client, headers = _client()
    created = client.post(
        "/api/v1/products",
        json=_product("Barcode item", "8901234567890", "IGNORED-CLIENT-SKU"),
        headers=headers,
    )
    assert created.status_code == 201, created.get_json()
    body = created.get_json()
    assert body["barcode"] == "8901234567890"
    assert body["sku"] == "8901234567890"
    assert len(body["retired_skus"]) == 1
    old_sku = body["retired_skus"][0]
    assert old_sku.startswith("OMA-")

    found_by_supplier = client.get("/api/v1/products?q=8901234567890", headers=headers)
    found_by_retired = client.get(f"/api/v1/products?q={old_sku}", headers=headers)
    assert [row["id"] for row in found_by_supplier.get_json()] == [body["id"]]
    assert [row["id"] for row in found_by_retired.get_json()] == [body["id"]]

    with app.app_context():
        product = db.session.get(Product, body["id"])
        assert product.sku == "8901234567890"
        assert product.barcode == "8901234567890"
        alias = ProductIdentifier.query.filter_by(value=old_sku).one()
        assert alias.status == "retired"
        assert alias.product_id == product.id


def test_supplier_barcode_can_replace_active_sku_repeatedly_without_losing_aliases():
    _, client, headers = _client()
    first = client.post("/api/v1/products", json=_product("First"), headers=headers).get_json()
    original = first["sku"]
    changed = client.patch(
        f"/api/v1/products/{first['id']}",
        json={"barcode": "5012345678900"},
        headers=headers,
    )
    assert changed.status_code == 200, changed.get_json()
    assert changed.get_json()["sku"] == "5012345678900"
    assert original in changed.get_json()["retired_skus"]

    changed_again = client.patch(
        f"/api/v1/products/{first['id']}",
        json={"barcode": "5012345678901"},
        headers=headers,
    )
    assert changed_again.status_code == 200, changed_again.get_json()
    assert changed_again.get_json()["sku"] == "5012345678901"
    assert set(changed_again.get_json()["retired_skus"]) == {original, "5012345678900"}


def test_supplier_barcode_and_retired_alias_cannot_be_claimed_by_another_product():
    _, client, headers = _client()
    first = client.post(
        "/api/v1/products", json=_product("First", "5012345678900"), headers=headers
    ).get_json()
    second = client.post("/api/v1/products", json=_product("Second"), headers=headers).get_json()

    duplicate_active = client.patch(
        f"/api/v1/products/{second['id']}",
        json={"barcode": first["sku"]},
        headers=headers,
    )
    assert duplicate_active.status_code == 400
    assert "already assigned" in duplicate_active.get_json()["error"]

    retired = first["retired_skus"][0]
    duplicate_alias = client.patch(
        f"/api/v1/products/{second['id']}",
        json={"barcode": retired},
        headers=headers,
    )
    assert duplicate_alias.status_code == 400
    assert "already assigned" in duplicate_alias.get_json()["error"]


def test_supplier_barcode_replacement_updates_linked_wholesale_catalog_sku():
    app, client, headers = _client()
    created = client.post("/api/v1/products", json=_product("Catalog-linked"), headers=headers).get_json()
    with app.app_context():
        product = db.session.get(Product, created["id"])
        catalog = ProductCatalog(slug="barcode-linked-test", name="Test catalog")
        db.session.add(catalog)
        db.session.flush()
        item = ProductCatalogItem(
            catalog=catalog, source_product_id=product.id,
            name=product.name, sku=product.sku, moq=1,
            unit_price=100, length_cm=1, width_cm=1, height_cm=1,
        )
        db.session.add(item)
        db.session.commit()
        item_id = item.id

    changed = client.patch(
        f"/api/v1/products/{created['id']}",
        json={"barcode": "5901234123457"},
        headers=headers,
    )
    assert changed.status_code == 200, changed.get_json()
    with app.app_context():
        item = db.session.get(ProductCatalogItem, item_id)
        assert item.sku == "5901234123457"


def test_supplier_barcode_is_not_silently_cleared():
    _, client, headers = _client()
    created = client.post(
        "/api/v1/products", json=_product("First", "5012345678900"), headers=headers
    ).get_json()
    cleared = client.patch(
        f"/api/v1/products/{created['id']}", json={"barcode": ""}, headers=headers
    )
    assert cleared.status_code == 400
    assert client.get("/api/v1/products?q=5012345678900", headers=headers).get_json()[0]["sku"] == "5012345678900"


def test_generated_barcode_image_encodes_active_sku():
    _, client, headers = _client()
    created = client.post("/api/v1/products", json=_product("First"), headers=headers).get_json()
    response = client.get(f"/api/v1/products/{created['id']}/barcode.png", headers=headers)
    assert response.status_code == 200
    assert response.mimetype == "image/png"
    assert response.data.startswith(b"\x89PNG\r\n\x1a\n")



def test_existing_manual_sku_can_be_replaced_with_oma_sku_and_old_sku_stays_searchable():
    app, client, headers = _client()
    with app.app_context():
        product = Product(
            name="Legacy manual SKU",
            sku="MY-OWN-SKU-77",
            cost=100,
            supplier_cost=100,
            selling_price=150,
        )
        db.session.add(product)
        db.session.commit()
        product_id = product.id

    generated = client.post(
        f"/api/v1/products/{product_id}/generate-oma-sku",
        json={"operation_id": "generate-oma-sku-test-1"},
        headers=headers,
    )
    assert generated.status_code == 200, generated.get_json()
    body = generated.get_json()
    assert body["sku"].startswith("OMA-")
    assert "MY-OWN-SKU-77" in body["retired_skus"]

    active = client.get(f"/api/v1/products?q={body['sku']}", headers=headers)
    retired = client.get("/api/v1/products?q=MY-OWN-SKU-77", headers=headers)
    assert [row["id"] for row in active.get_json()] == [product_id]
    assert [row["id"] for row in retired.get_json()] == [product_id]

    with app.app_context():
        old = ProductIdentifier.query.filter_by(
            product_id=product_id, value="MY-OWN-SKU-77"
        ).one()
        current = ProductIdentifier.query.filter_by(
            product_id=product_id, value=body["sku"]
        ).one()
        assert old.status == "retired"
        assert current.status == "active"
        assert current.source == "generated"


def test_generate_oma_sku_refuses_to_replace_supplier_barcode():
    _, client, headers = _client()
    created = client.post(
        "/api/v1/products",
        json=_product("Supplier barcode item", "8901234567890"),
        headers=headers,
    ).get_json()
    response = client.post(
        f"/api/v1/products/{created['id']}/generate-oma-sku",
        json={"operation_id": "generate-oma-sku-test-2"},
        headers=headers,
    )
    assert response.status_code == 400
    assert "supplier barcode" in response.get_json()["error"].lower()
