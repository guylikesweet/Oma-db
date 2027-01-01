"""Product thumbnails are compact, revision-aware JPEGs for mobile clients."""

from datetime import datetime, timedelta
from io import BytesIO

from PIL import Image
from sqlalchemy import inspect
from werkzeug.security import generate_password_hash

from app import create_app, db
from app.models import Product, User


class TestConfig:
    SECRET_KEY = "product-thumbnail-test"
    SQLALCHEMY_DATABASE_URI = "sqlite:///:memory:"
    SQLALCHEMY_TRACK_MODIFICATIONS = False
    TESTING = True


def _png(width, height, color):
    output = BytesIO()
    noise = Image.effect_noise((width, height), 90).convert("RGB")
    tint = Image.new("RGB", (width, height), color)
    Image.blend(noise, tint, 0.45).save(
        output, format="PNG", compress_level=1,
    )
    return output.getvalue()


def test_product_thumbnail_is_compact_cached_and_replaced_after_server_update():
    app = create_app(TestConfig)
    with app.app_context():
        db.create_all()
        user = User(
            username="thumbnail-admin",
            password_hash=generate_password_hash("thumbnail-password-123"),
            role="admin",
            is_primary_admin=True,
            is_active=True,
        )
        product = Product(
            name="Thumbnail test product",
            sku="OMA-THUMB-1",
            image_data=_png(1600, 1200, (210, 30, 30)),
            image_mimetype="image/png",
            image_updated_at=datetime.utcnow(),
        )
        db.session.add_all([user, product])
        db.session.commit()
        product_id = product.id
        db.session.expunge_all()
        catalogue_product = Product.query.get(product_id)
        unloaded = inspect(catalogue_product).unloaded
        assert "image_data" in unloaded
        assert "thumbnail_data" in unloaded

    client = app.test_client()
    login = client.post(
        "/api/v1/auth/login",
        json={
            "username": "thumbnail-admin",
            "password": "thumbnail-password-123",
            "device_id": "thumbnail-test-device",
            "device_name": "Thumbnail test",
        },
    )
    assert login.status_code == 200
    headers = {"Authorization": f"Bearer {login.get_json()['token']}"}

    first = client.get(f"/api/v1/products/{product_id}/thumbnail", headers=headers)
    assert first.status_code == 200
    assert first.mimetype == "image/jpeg"
    assert len(first.data) < len(_png(1600, 1200, (210, 30, 30)))

    with Image.open(BytesIO(first.data)) as thumb:
        assert thumb.format == "JPEG"
        assert max(thumb.size) <= 768
        assert thumb.mode == "RGB"

    with app.app_context():
        product = db.session.get(Product, product_id)
        assert product.thumbnail_data == first.data
        old_revision = product.thumbnail_image_updated_at
        product.image_data = _png(1600, 1200, (20, 40, 210))
        product.image_updated_at = datetime.utcnow() + timedelta(seconds=2)
        db.session.commit()

    second = client.get(f"/api/v1/products/{product_id}/thumbnail", headers=headers)
    assert second.status_code == 200
    assert second.data != first.data

    with app.app_context():
        product = db.session.get(Product, product_id)
        assert product.thumbnail_image_updated_at == product.image_updated_at
        assert product.thumbnail_image_updated_at != old_revision


def test_catalogue_response_does_not_lazy_load_full_photo_or_thumbnail_blobs():
    from sqlalchemy import event

    app = create_app(TestConfig)
    with app.app_context():
        db.create_all()
        user = User(
            username="thumbnail-list-admin",
            password_hash=generate_password_hash("thumbnail-password-123"),
            role="admin",
            is_primary_admin=True,
            is_active=True,
        )
        product = Product(
            name="Catalogue image product",
            sku="OMA-THUMB-LIST",
            image_data=_png(1600, 1200, (210, 30, 30)),
            image_mimetype="image/png",
            image_updated_at=datetime.utcnow(),
        )
        db.session.add_all([user, product])
        db.session.commit()

    client = app.test_client()
    login = client.post(
        "/api/v1/auth/login",
        json={
            "username": "thumbnail-list-admin",
            "password": "thumbnail-password-123",
            "device_id": "thumbnail-list-device",
            "device_name": "Thumbnail list test",
        },
    )
    assert login.status_code == 200
    headers = {"Authorization": f"Bearer {login.get_json()['token']}"}

    statements = []
    def capture(_connection, _cursor, statement, _parameters, _context, _executemany):
        if "SELECT" in statement.upper():
            statements.append(statement.lower())

    with app.app_context():
        event.listen(db.engine, "before_cursor_execute", capture)
        try:
            response = client.get("/api/v1/products?limit=500", headers=headers)
        finally:
            event.remove(db.engine, "before_cursor_execute", capture)

    assert response.status_code == 200
    payload = response.get_json()
    assert payload[0]["has_image"] is True
    assert payload[0]["image_url"].endswith("/image")
    assert not any("image_data" in statement for statement in statements)
    assert not any("thumbnail_data" in statement for statement in statements)
