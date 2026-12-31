"""Regression tests for independent catalog records and image rules."""
import base64
import hashlib
import io

from PIL import Image
from werkzeug.security import generate_password_hash

from app import create_app, db
from app.models import ApiSession, AppSettings, Product, User
from app.catalog_models import ProductCatalog, ProductCatalogItem, ProductCatalogImage, ProductCatalogPdf


class CatalogTestConfig:
    SECRET_KEY = "catalog-test-secret"
    SQLALCHEMY_DATABASE_URI = "sqlite:///:memory:"
    SQLALCHEMY_TRACK_MODIFICATIONS = False
    TESTING = True


def _client():
    app = create_app(CatalogTestConfig)
    with app.app_context():
        db.create_all()
        user = User(username="catalog-admin", password_hash=generate_password_hash("password"),
                    role="admin", is_primary_admin=True, is_active=True)
        db.session.add(user)
        db.session.flush()
        token = "catalog-api-test-token"
        db.session.add(ApiSession(user_id=user.id, token_hash=hashlib.sha256(token.encode()).hexdigest(),
                                  device_id="catalog-test-device", device_name="Test",
                                  expires_at=__import__("datetime").datetime.utcnow() + __import__("datetime").timedelta(days=1),
                                  last_activity_at=__import__("datetime").datetime.utcnow()))
        db.session.commit()
    return app, app.test_client(), {"Authorization": f"Bearer {token}"}


def _image():
    output = io.BytesIO()
    Image.new("RGB", (16, 16), "green").save(output, format="JPEG")
    return base64.b64encode(output.getvalue()).decode()


def _payload(**overrides):
    data = {"name": "Catalog item", "sku": "CAT-001", "moq": 2, "description": "Presentation copy",
            "unit_price": "1250.00", "length_cm": "10", "width_cm": "8", "height_cm": "4",
            "images": [{"image_base64": _image(), "filename": "front.jpg", "is_thumbnail": True}]}
    data.update(overrides)
    return data


def test_catalog_item_create_and_update_are_independent_from_inventory():
    app, client, headers = _client()
    with app.app_context():
        product = Product(name="Inventory source", sku="INV-1", selling_price=500, stock=20,
                          length_cm=5, width_cm=5, height_cm=5)
        db.session.add(product)
        db.session.commit()
        product_id = product.id
    created = client.post("/api/v1/catalog/items", json=_payload(), headers=headers)
    assert created.status_code == 201, created.get_json()
    item_id = created.get_json()["id"]
    changed = client.patch(f"/api/v1/catalog/items/{item_id}",
                           json={"name": "Marketing name", "unit_price": "2000", "moq": 6},
                           headers=headers)
    assert changed.status_code == 200
    with app.app_context():
        inventory = db.session.get(Product, product_id)
        assert inventory.name == "Inventory source"
        assert str(inventory.selling_price) == "500.00"
        item = db.session.get(ProductCatalogItem, item_id)
        assert item.name == "Marketing name"
        assert item.moq == 6
        assert len(item.images) == 1
        assert item.images[0].is_thumbnail


def test_manual_catalog_items_receive_unique_automatic_skus():
    _, client, headers = _client()
    first = client.post("/api/v1/catalog/items", json=_payload(sku=""), headers=headers)
    second = client.post("/api/v1/catalog/items", json=_payload(sku=""), headers=headers)
    assert first.status_code == 201, first.get_json()
    assert second.status_code == 201, second.get_json()
    first_sku = first.get_json()["sku"]
    second_sku = second.get_json()["sku"]
    assert first_sku.startswith("OMA-CAT-")
    assert second_sku.startswith("OMA-CAT-")
    assert first_sku != second_sku


def test_catalog_rejects_item_without_image_and_preserves_last_image():
    _, client, headers = _client()
    no_image = client.post("/api/v1/catalog/items", json=_payload(images=[]), headers=headers)
    assert no_image.status_code == 400
    created = client.post("/api/v1/catalog/items", json=_payload(), headers=headers)
    image_id = created.get_json()["images"][0]["id"]
    rejected = client.delete(f"/api/v1/catalog/images/{image_id}", headers=headers)
    assert rejected.status_code == 409


def test_import_copies_product_photo_and_requires_valid_dimensions():
    app, client, headers = _client()
    with app.app_context():
        product = Product(name="Imported product", sku="IMP-1", selling_price=900, stock=7,
                          length_cm=3, width_cm=4, height_cm=5,
                          image_data=base64.b64decode(_image()), image_mimetype="image/jpeg")
        db.session.add(product)
        db.session.commit()
        product_id = product.id
    response = client.post("/api/v1/catalog/items/import", json={"product_id": product_id}, headers=headers)
    assert response.status_code == 201, response.get_json()
    assert response.get_json()["sku"] == "IMP-1"
    assert response.get_json()["image_count"] == 1
    with app.app_context():
        assert ProductCatalogItem.query.count() == 1
        assert ProductCatalogImage.query.count() == 1


def test_staff_cannot_modify_catalog():
    app, client, headers = _client()
    with app.app_context():
        staff = User(username="catalog-staff", password_hash=generate_password_hash("password"),
                     role="staff", is_active=True)
        db.session.add(staff)
        db.session.flush()
        token = "catalog-staff-token"
        db.session.add(ApiSession(user_id=staff.id, token_hash=hashlib.sha256(token.encode()).hexdigest(),
                                  device_id="staff-device", device_name="Staff",
                                  expires_at=__import__("datetime").datetime.utcnow() + __import__("datetime").timedelta(days=1),
                                  last_activity_at=__import__("datetime").datetime.utcnow()))
        db.session.commit()
    response = client.post("/api/v1/catalog/items", json=_payload(), headers={"Authorization": f"Bearer {token}"})
    assert response.status_code == 403


def test_import_accepts_catalog_only_dimensions_without_mutating_inventory():
    app, client, headers = _client()
    with app.app_context():
        product = Product(
            name="No inventory dimensions", sku="NO-DIMS", selling_price=700, stock=3,
            image_data=base64.b64decode(_image()), image_mimetype="image/jpeg",
        )
        db.session.add(product)
        db.session.commit()
        product_id = product.id

    response = client.post(
        "/api/v1/catalog/items/import",
        json={
            "product_id": product_id,
            "moq": 5,
            "unit_price": "1250.50",
            "length_cm": "12",
            "width_cm": "8",
            "height_cm": "4",
        },
        headers=headers,
    )
    assert response.status_code == 201, response.get_json()
    imported = response.get_json()
    assert imported["moq"] == 5
    assert imported["unit_price"] == "1250.50"
    assert imported["length_cm"] == "12.00"

    with app.app_context():
        inventory = db.session.get(Product, product_id)
        assert inventory.length_cm is None
        assert inventory.width_cm is None
        assert inventory.height_cm is None
        assert str(inventory.selling_price) == "700.00"



def _add_catalog_item(client, headers, sku="PDF-001"):
    response = client.post("/api/v1/catalog/items", json=_payload(sku=sku), headers=headers)
    assert response.status_code == 201, response.get_json()
    return response.get_json()


def test_catalog_pdf_preview_saved_download_and_validity_date():
    app, client, headers = _client()
    item = _add_catalog_item(client, headers)
    extra_photo = client.post(
        f"/api/v1/catalog/items/{item['id']}/images",
        json={"image_base64": _image(), "filename": "alternate.jpg"},
        headers=headers,
    )
    assert extra_photo.status_code == 201
    preview = client.post("/api/v1/catalog/pdfs/preview", headers=headers)
    assert preview.status_code == 200
    assert preview.mimetype == "application/pdf"
    assert preview.data.startswith(b"%PDF")

    generated = client.post("/api/v1/catalog/pdfs", headers=headers)
    assert generated.status_code == 201, generated.get_json()
    pdf = generated.get_json()["pdf"]
    assert pdf["version"] == 1
    assert pdf["is_current"] is True
    assert pdf["valid_as_of"]
    downloaded = client.get(f"/api/v1/catalog/pdfs/{pdf['id']}/download", headers=headers)
    assert downloaded.status_code == 200
    assert downloaded.mimetype == "application/pdf"
    assert downloaded.data.startswith(b"%PDF")
    listing = client.get("/api/v1/catalog/pdfs", headers=headers)
    assert listing.get_json()["count"] == 1
    with app.app_context():
        saved = db.session.get(ProductCatalogPdf, pdf["id"])
        assert saved is not None
        assert saved.pdf_data.startswith(b"%PDF")
        assert saved.settings_updated_at is not None
        settings = db.session.get(AppSettings, 1)
        settings.business_phone = "08030000000"
        db.session.commit()

    stale = client.get("/api/v1/catalog/pdfs", headers=headers).get_json()["pdfs"][0]
    assert stale["is_current"] is False
    regenerated = client.post("/api/v1/catalog/pdfs", headers=headers)
    assert regenerated.status_code == 201
    assert regenerated.get_json()["pdf"]["version"] == 2
    assert regenerated.get_json()["pdf"]["is_current"] is True


def test_catalog_pdf_archive_retains_latest_ten_and_deletes_older_versions():
    app, client, headers = _client()
    _add_catalog_item(client, headers)
    generated = []
    for _ in range(11):
        response = client.post("/api/v1/catalog/pdfs", headers=headers)
        assert response.status_code == 201, response.get_json()
        generated.append(response.get_json()["pdf"])
    listing = client.get("/api/v1/catalog/pdfs", headers=headers).get_json()
    assert listing["count"] == 10
    assert [row["version"] for row in listing["pdfs"]] == list(range(11, 1, -1))
    assert client.get(
        f"/api/v1/catalog/pdfs/{generated[0]['id']}/download", headers=headers
    ).status_code == 404
    assert client.delete(
        f"/api/v1/catalog/pdfs/{generated[-1]['id']}", headers=headers
    ).status_code == 200
    assert client.get("/api/v1/catalog/pdfs", headers=headers).get_json()["count"] == 9
    next_pdf = client.post("/api/v1/catalog/pdfs", headers=headers)
    assert next_pdf.status_code == 201
    assert next_pdf.get_json()["pdf"]["version"] == 12
    assert client.get("/api/v1/catalog/pdfs", headers=headers).get_json()["count"] == 10
    with app.app_context():
        assert ProductCatalogPdf.query.count() == 10


def test_catalog_marketing_profile_updates_validity_date_and_staff_cannot_change_it():
    app, client, headers = _client()
    _add_catalog_item(client, headers)
    before = client.get("/api/v1/catalog", headers=headers).get_json()["updated_at"]
    updated = client.patch(
        "/api/v1/catalog/profile",
        json={
            "tagline": "Better trade. Brighter growth.",
            "about_text": "Oma helps Nigerian businesses trade with confidence.",
            "contact_email": "hello@example.test",
            "website": "https://omabuy.example",
        },
        headers=headers,
    )
    assert updated.status_code == 200
    catalog = client.get("/api/v1/catalog", headers=headers).get_json()
    assert catalog["tagline"] == "Better trade. Brighter growth."
    assert catalog["about_text"].startswith("Oma helps")
    assert catalog["updated_at"] != before

    with app.app_context():
        staff = User(username="catalog-profile-staff", password_hash=generate_password_hash("password"),
                     role="staff", is_active=True)
        db.session.add(staff)
        db.session.flush()
        token = "catalog-profile-staff-token"
        db.session.add(ApiSession(
            user_id=staff.id, token_hash=hashlib.sha256(token.encode()).hexdigest(),
            device_id="profile-staff", device_name="Staff",
            expires_at=__import__("datetime").datetime.utcnow() + __import__("datetime").timedelta(days=1),
            last_activity_at=__import__("datetime").datetime.utcnow(),
        ))
        db.session.commit()
    denied = client.patch(
        "/api/v1/catalog/profile", json={"tagline": "Staff edit"},
        headers={"Authorization": f"Bearer {token}"},
    )
    assert denied.status_code == 403
    blank_story = client.patch(
        "/api/v1/catalog/profile", json={"about_text": " "}, headers=headers,
    )
    assert blank_story.status_code == 400


def test_catalog_rejects_numeric_overflow_as_validation_error():
    _, client, headers = _client()
    too_expensive = client.post(
        "/api/v1/catalog/items",
        json=_payload(unit_price="10000000000.00"),
        headers=headers,
    )
    assert too_expensive.status_code == 400
    assert "unit price" in too_expensive.get_json()["error"].lower()

    too_large = client.post(
        "/api/v1/catalog/items",
        json=_payload(length_cm="100000000.00"),
        headers=headers,
    )
    assert too_large.status_code == 400
    assert "length" in too_large.get_json()["error"].lower()


def test_catalog_rejects_non_finite_moq_without_server_error():
    app, client, headers = _client()
    created = client.post(
        "/api/v1/catalog/items",
        json=_payload(),
        headers=headers,
    )
    assert created.status_code == 201, created.get_json()
    item_id = created.get_json()["id"]

    for value in (float("inf"), float("-inf"), float("nan")):
        rejected_create = client.post(
            "/api/v1/catalog/items",
            json=_payload(sku=f"BAD-{str(value)}", moq=value),
            headers=headers,
        )
        assert rejected_create.status_code == 400, rejected_create.get_json()

        rejected_update = client.patch(
            f"/api/v1/catalog/items/{item_id}",
            json={"moq": value},
            headers=headers,
        )
        assert rejected_update.status_code == 400, rejected_update.get_json()

    with app.app_context():
        item = db.session.get(ProductCatalogItem, item_id)
        assert item.moq == 2


def test_catalog_import_rejects_overflowing_product_identifier():
    _, client, headers = _client()
    response = client.post(
        "/api/v1/catalog/items/import",
        json={"product_id": float("inf")},
        headers=headers,
    )
    assert response.status_code == 400
    assert "valid product" in response.get_json()["error"].lower()
