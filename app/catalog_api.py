"""Authenticated API for Oma's independently managed product catalog."""
import base64
import binascii
import io
import secrets
from datetime import datetime
from decimal import Decimal, InvalidOperation

from flask import Blueprint, g, jsonify, request, send_file
from PIL import Image, UnidentifiedImageError
from sqlalchemy.exc import IntegrityError

from app import db
from app.api import require_api_token
from app.access import require_admin_api
from app.models import Product, ProductIdentifier
from app.services.product_identifiers import ensure_product_sku
from app.catalog_models import ProductCatalog, ProductCatalogItem, ProductCatalogImage

catalog_bp = Blueprint("catalog_api", __name__, url_prefix="/api/v1/catalog")
MAX_IMAGE_BYTES = 8 * 1024 * 1024
MAX_IMAGES_PER_ITEM = 12


def _json_body():
    payload = request.get_json(silent=True)
    return payload if isinstance(payload, dict) else {}


def _catalog():
    catalog = ProductCatalog.query.filter_by(slug="oma-main").first()
    if catalog is None:
        catalog = ProductCatalog(slug="oma-main", name="Oma Product Catalog")
        db.session.add(catalog)
        db.session.flush()
    return catalog


def _number(payload, key, *, minimum=None, maximum=None):
    try:
        value = Decimal(str(payload.get(key, "")).strip())
    except (InvalidOperation, AttributeError, ValueError):
        raise ValueError(f"{key.replace('_', ' ').capitalize()} must be a valid number.")
    if (
        not value.is_finite()
        or (minimum is not None and value < minimum)
        or (maximum is not None and value > maximum)
    ):
        bounds = (
            f"between {minimum} and {maximum}"
            if minimum is not None and maximum is not None
            else f"at least {minimum}"
            if minimum is not None
            else f"no more than {maximum}"
        )
        raise ValueError(f"{key.replace('_', ' ').capitalize()} must be {bounds}.")
    return value


def _touch(catalog):
    catalog.updated_at = datetime.utcnow()
    catalog.updated_by_user_id = g.api_user.id


def _image_bytes(raw):
    if not isinstance(raw, dict):
        raise ValueError("Each catalog image must be an image object.")
    encoded = raw.get("image_base64") or raw.get("data")
    if not isinstance(encoded, str) or not encoded:
        raise ValueError("Each catalog image must include image_base64.")
    if encoded.startswith("data:") and "," in encoded:
        encoded = encoded.split(",", 1)[1]
    try:
        data = base64.b64decode(encoded, validate=True)
    except (binascii.Error, ValueError):
        raise ValueError("A catalog image is not valid base64.")
    if not data or len(data) > MAX_IMAGE_BYTES:
        raise ValueError("Each catalog image must be smaller than 8 MB.")
    try:
        with Image.open(io.BytesIO(data)) as image:
            if image.width < 1 or image.height < 1 or image.width * image.height > 40_000_000:
                raise ValueError("Catalog images must be no larger than 40 megapixels.")
            fmt = (image.format or "").upper()
            image.verify()
    except (UnidentifiedImageError, OSError, ValueError):
        raise ValueError("Catalog images must be valid JPEG, PNG or WEBP files.")
    mime = {"JPEG": "image/jpeg", "PNG": "image/png", "WEBP": "image/webp"}.get(fmt)
    if mime is None:
        raise ValueError("Catalog images must be JPEG, PNG or WEBP files.")
    return data, mime


def _item_json(item):
    images = sorted(item.images, key=lambda image: (not image.is_thumbnail, image.sort_order, image.id))
    return {
        "id": item.id,
        "source_product_id": item.source_product_id,
        "name": item.name,
        "sku": item.sku,
        "moq": item.moq,
        "description": item.description or "",
        "unit_price": str(item.unit_price),
        "length_cm": str(item.length_cm),
        "width_cm": str(item.width_cm),
        "height_cm": str(item.height_cm),
        "sort_order": item.sort_order,
        "image_count": len(images),
        "thumbnail_image_id": next((image.id for image in images if image.is_thumbnail), images[0].id if images else None),
        "images": [
            {"id": image.id, "filename": image.filename or "", "mimetype": image.mimetype,
             "is_thumbnail": image.is_thumbnail, "url": f"/api/v1/catalog/images/{image.id}"}
            for image in images
        ],
        "created_at": item.created_at.isoformat() if item.created_at else None,
        "updated_at": item.updated_at.isoformat() if item.updated_at else None,
    }



def _generated_catalog_sku(item_id):
    base = f"OMA-CAT-{item_id:06d}"
    candidate = base
    suffix = 1
    while (
        Product.query.filter(Product.sku == candidate).first()
        or Product.query.filter(Product.barcode == candidate).first()
        or ProductIdentifier.query.filter_by(normalized_value=candidate.upper()).first()
        or ProductCatalogItem.query.filter_by(sku=candidate).first()
    ):
        suffix += 1
        candidate = f"{base}-{suffix}"
    return candidate

def _catalog_json(catalog):
    items = sorted(catalog.items, key=lambda item: (item.sort_order, item.id))
    return {
        "id": catalog.id,
        "name": catalog.name,
        "tagline": catalog.tagline,
        "about_text": catalog.about_text,
        "contact_email": catalog.contact_email or "",
        "website": catalog.website or "",
        "updated_at": catalog.updated_at.isoformat() if catalog.updated_at else None,
        "item_count": len(items),
        "items": [_item_json(item) for item in items],
    }


@catalog_bp.get("")
@require_api_token
def get_catalog():
    catalog = _catalog()
    db.session.commit()
    return jsonify(_catalog_json(catalog))


@catalog_bp.post("/items")
@require_api_token
@require_admin_api
def create_catalog_item():
    payload = _json_body()
    try:
        name = str(payload.get("name") or "").strip()
        if not name:
            raise ValueError("Product name is required.")
        if len(name) > 255:
            raise ValueError("Product name must be 255 characters or fewer.")
        if len(str(payload.get("description") or "")) > 2000:
            raise ValueError("Description must be 2,000 characters or fewer.")
        moq = int(payload.get("moq", 1))
        if moq < 1 or moq > 2147483647:
            raise ValueError("MOQ must be between 1 and 2,147,483,647.")
        price = _number(payload, "unit_price", minimum=Decimal("0"), maximum=Decimal("9999999999.99"))
        length = _number(payload, "length_cm", minimum=Decimal("0.01"), maximum=Decimal("99999999.99"))
        width = _number(payload, "width_cm", minimum=Decimal("0.01"), maximum=Decimal("99999999.99"))
        height = _number(payload, "height_cm", minimum=Decimal("0.01"), maximum=Decimal("99999999.99"))
        raw_images = payload.get("images") or []
        if not isinstance(raw_images, list) or not raw_images:
            raise ValueError("Add at least one product image before saving the catalog item.")
        if len(raw_images) > MAX_IMAGES_PER_ITEM:
            raise ValueError(f"A catalog item can have at most {MAX_IMAGES_PER_ITEM} images.")
        prepared = [_image_bytes(raw) for raw in raw_images]
        catalog = _catalog()
        item = ProductCatalogItem(
            catalog=catalog, name=name, sku=f"PENDING-{secrets.token_hex(8)}", moq=moq,
            description=str(payload.get("description") or "").strip() or None,
            unit_price=price, length_cm=length, width_cm=width, height_cm=height,
            sort_order=max([row.sort_order for row in catalog.items], default=-1) + 1,
        )
        db.session.add(item)
        db.session.flush()
        item.sku = _generated_catalog_sku(item.id)
        thumbnail_index = next(
            (index for index, raw in enumerate(raw_images) if bool(raw.get("is_thumbnail"))),
            0,
        )
        for index, ((data, mime), raw) in enumerate(zip(prepared, raw_images)):
            db.session.add(ProductCatalogImage(
                item=item, image_data=data, mimetype=mime,
                filename=str(raw.get("filename") or f"catalog-{item.id}-{index + 1}")[:255],
                sort_order=index, is_thumbnail=index == thumbnail_index,
            ))
        _touch(catalog)
        db.session.commit()
        return jsonify(_item_json(item)), 201
    except (ValueError, TypeError, OverflowError) as exc:
        db.session.rollback()
        return jsonify({"error": str(exc)}), 400
    except IntegrityError:
        db.session.rollback()
        return jsonify({"error": "That SKU already exists in this catalog."}), 409


@catalog_bp.post("/items/import")
@require_api_token
@require_admin_api
def import_product():
    payload = _json_body()
    try:
        product_id = int(payload.get("product_id"))
    except (TypeError, ValueError, OverflowError):
        return jsonify({"error": "Choose a valid product to import."}), 400
    product = db.session.get(Product, product_id)
    if product is None:
        return jsonify({"error": "The selected inventory product no longer exists."}), 404
    if not product.image_data:
        return jsonify({"error": "This product has no photo. Add a product photo first, then import it."}), 422
    ensure_product_sku(product)
    catalog = _catalog()
    if ProductCatalogItem.query.filter_by(catalog_id=catalog.id, source_product_id=product.id).first():
        return jsonify({"error": "This inventory product has already been imported into the catalog."}), 409
    sku = (product.sku or f"OMA-{product.id}").strip()
    if ProductCatalogItem.query.filter_by(catalog_id=catalog.id, sku=sku).first():
        return jsonify({"error": "This product SKU is already in the catalog."}), 409
    try:
        moq = int(payload.get("moq", 1))
        if moq < 1 or moq > 2147483647:
            raise ValueError("MOQ must be between 1 and 2,147,483,647.")
        unit_price = _number(payload, "unit_price", minimum=Decimal("0"), maximum=Decimal("9999999999.99")) if "unit_price" in payload else (product.selling_price or Decimal("0"))
        dimensions = {}
        for key in ("length_cm", "width_cm", "height_cm"):
            source_value = getattr(product, key)
            dimensions[key] = (
                _number(payload, key, minimum=Decimal("0.01"), maximum=Decimal("99999999.99"))
                if key in payload else source_value
            )
            if dimensions[key] is None or Decimal(str(dimensions[key])) <= 0:
                return jsonify({
                    "error": "Enter the unit length, width and height for this catalog item. These values are saved only in the catalog and will not change inventory."
                }), 422
    except (ValueError, TypeError, OverflowError) as exc:
        return jsonify({"error": str(exc)}), 400
    item = ProductCatalogItem(
        catalog=catalog, source_product_id=product.id,
        name=product.name, sku=sku, moq=moq,
        unit_price=unit_price,
        length_cm=dimensions["length_cm"], width_cm=dimensions["width_cm"], height_cm=dimensions["height_cm"],
        sort_order=max([row.sort_order for row in catalog.items], default=-1) + 1,
    )
    db.session.add(item)
    db.session.flush()
    db.session.add(ProductCatalogImage(
        item=item, image_data=product.image_data,
        mimetype=product.image_mimetype or "image/jpeg",
        filename=product.image_filename or f"product-{product.id}",
        sort_order=0, is_thumbnail=True,
    ))
    _touch(catalog)
    try:
        db.session.commit()
    except IntegrityError:
        db.session.rollback()
        return jsonify({"error": "This product SKU is already in the catalog."}), 409
    return jsonify(_item_json(item)), 201


@catalog_bp.patch("/items/<int:item_id>")
@require_api_token
@require_admin_api
def update_catalog_item(item_id):
    item = db.session.get(ProductCatalogItem, item_id)
    if item is None:
        return jsonify({"error": "Catalog item not found."}), 404
    payload = _json_body()
    try:
        name = str(payload.get("name", item.name) or "").strip()
        sku = str(payload.get("sku", item.sku) or "").strip()
        if not name or not sku:
            raise ValueError("Product name and SKU are required.")
        if len(name) > 255 or len(sku) > 128:
            raise ValueError("Product name must be 255 characters or fewer and SKU 128 characters or fewer.")
        if len(str(payload.get("description", item.description or "") or "")) > 2000:
            raise ValueError("Description must be 2,000 characters or fewer.")
        moq = int(payload.get("moq", item.moq))
        if moq < 1 or moq > 2147483647:
            raise ValueError("MOQ must be between 1 and 2,147,483,647.")
        item.name, item.sku, item.moq = name, sku, moq
        item.description = str(payload.get("description", item.description or "") or "").strip() or None
        item.unit_price = _number(payload, "unit_price", minimum=Decimal("0"), maximum=Decimal("9999999999.99")) if "unit_price" in payload else item.unit_price
        for key in ("length_cm", "width_cm", "height_cm"):
            if key in payload:
                setattr(item, key, _number(payload, key, minimum=Decimal("0.01"), maximum=Decimal("99999999.99")))
        _touch(item.catalog)
        db.session.commit()
        return jsonify(_item_json(item))
    except (ValueError, TypeError, OverflowError) as exc:
        db.session.rollback()
        return jsonify({"error": str(exc)}), 400
    except IntegrityError:
        db.session.rollback()
        return jsonify({"error": "That SKU already exists in this catalog."}), 409


@catalog_bp.delete("/items/<int:item_id>")
@require_api_token
@require_admin_api
def delete_catalog_item(item_id):
    item = db.session.get(ProductCatalogItem, item_id)
    if item is None:
        return jsonify({"error": "Catalog item not found."}), 404
    catalog = item.catalog
    db.session.delete(item)
    _touch(catalog)
    db.session.commit()
    return jsonify({"success": True})


@catalog_bp.post("/items/<int:item_id>/images")
@require_api_token
@require_admin_api
def add_catalog_image(item_id):
    item = db.session.get(ProductCatalogItem, item_id)
    if item is None:
        return jsonify({"error": "Catalog item not found."}), 404
    if len(item.images) >= MAX_IMAGES_PER_ITEM:
        return jsonify({"error": f"A catalog item can have at most {MAX_IMAGES_PER_ITEM} images."}), 400
    try:
        data, mime = _image_bytes(_json_body())
        make_thumbnail = bool((_json_body()).get("is_thumbnail")) or not item.images
        if make_thumbnail:
            for image in item.images:
                image.is_thumbnail = False
        image = ProductCatalogImage(
            item=item, image_data=data, mimetype=mime,
            filename=str((_json_body()).get("filename") or "catalog-image"),
            sort_order=max([row.sort_order for row in item.images], default=-1) + 1,
            is_thumbnail=make_thumbnail,
        )
        db.session.add(image)
        _touch(item.catalog)
        db.session.commit()
        return jsonify({"id": image.id, "is_thumbnail": image.is_thumbnail}), 201
    except ValueError as exc:
        db.session.rollback()
        return jsonify({"error": str(exc)}), 400


@catalog_bp.delete("/images/<int:image_id>")
@require_api_token
@require_admin_api
def delete_catalog_image(image_id):
    image = db.session.get(ProductCatalogImage, image_id)
    if image is None:
        return jsonify({"error": "Catalog image not found."}), 404
    item, catalog = image.item, image.item.catalog
    if len(item.images) <= 1:
        return jsonify({"error": "Every catalog item must retain at least one image."}), 409
    was_thumbnail = image.is_thumbnail
    db.session.delete(image)
    db.session.flush()
    remaining = sorted((row for row in item.images if row.id != image.id), key=lambda row: (row.sort_order, row.id))
    if was_thumbnail and remaining:
        remaining[0].is_thumbnail = True
    _touch(catalog)
    db.session.commit()
    return jsonify({"success": True})


@catalog_bp.post("/images/<int:image_id>/thumbnail")
@require_api_token
@require_admin_api
def set_catalog_thumbnail(image_id):
    image = db.session.get(ProductCatalogImage, image_id)
    if image is None:
        return jsonify({"error": "Catalog image not found."}), 404
    for row in image.item.images:
        row.is_thumbnail = row.id == image.id
    _touch(image.item.catalog)
    db.session.commit()
    return jsonify({"success": True})


@catalog_bp.get("/images/<int:image_id>")
@require_api_token
def get_catalog_image(image_id):
    image = db.session.get(ProductCatalogImage, image_id)
    if image is None:
        return jsonify({"error": "Catalog image not found."}), 404
    response = send_file(io.BytesIO(image.image_data), mimetype=image.mimetype, max_age=300)
    response.headers["Cache-Control"] = "private, max-age=300"
    return response


@catalog_bp.post("/reorder")
@require_api_token
@require_admin_api
def reorder_catalog_items():
    payload = _json_body()
    ids = payload.get("item_ids")
    if not isinstance(ids, list) or any(not isinstance(value, int) for value in ids):
        return jsonify({"error": "item_ids must be a list of catalog item IDs."}), 400
    catalog = _catalog()
    items = {item.id: item for item in catalog.items}
    if len(ids) != len(items) or set(ids) != set(items):
        return jsonify({"error": "The order must include every catalog item exactly once."}), 400
    for position, item_id in enumerate(ids):
        items[item_id].sort_order = position
    _touch(catalog)
    db.session.commit()
    return jsonify(_catalog_json(catalog))
