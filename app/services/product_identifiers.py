"""Product SKU generation and immutable identifier history."""
from datetime import datetime

from sqlalchemy import func

from app import db
from app.models import Product, ProductIdentifier


def normalize_identifier(value):
    return " ".join(str(value or "").strip().split()).upper()


def _record(product, value, *, status, source):
    value = str(value or "").strip()
    normalized = normalize_identifier(value)
    if not normalized:
        raise ValueError("Product identifier cannot be empty.")
    existing = ProductIdentifier.query.filter_by(normalized_value=normalized).first()
    if existing is not None:
        if existing.product_id != product.id:
            raise ValueError("This SKU/barcode is already assigned to another product.")
        existing.value = value
        existing.status = status
        existing.source = source
        existing.retired_at = datetime.utcnow() if status == "retired" else None
        return existing
    row = ProductIdentifier(
        product_id=product.id, value=value, normalized_value=normalized,
        status=status, source=source,
        retired_at=datetime.utcnow() if status == "retired" else None,
    )
    db.session.add(row)
    return row


def ensure_product_sku(product):
    """Assign an Oma SKU after insert unless a supplier barcode is already active."""
    if product.id is None:
        db.session.flush()
    from app.catalog_models import ProductCatalogItem
    if not product.sku:
        base = f"OMA-{product.id:06d}"
        candidate = base
        suffix = 1
        while (
            Product.query.filter(Product.sku == candidate, Product.id != product.id).first()
            or ProductIdentifier.query.filter_by(normalized_value=normalize_identifier(candidate)).first()
            or ProductCatalogItem.query.filter(
                ProductCatalogItem.sku == candidate,
                func.coalesce(ProductCatalogItem.source_product_id, -1) != product.id,
            ).first()
        ):
            suffix += 1
            candidate = f"{base}-{suffix}"
        product.sku = candidate
        _record(product, candidate, status="active", source="generated")
    else:
        _record(product, product.sku, status="active", source="legacy")
    if product.barcode:
        return replace_with_supplier_barcode(product, product.barcode)
    return product.sku



def generate_oma_sku(product):
    """Replace a manually assigned SKU with a collision-safe Oma system SKU."""
    if product.barcode:
        raise ValueError("A supplier barcode is already the active SKU and cannot be replaced.")
    if product.id is None:
        db.session.flush()
    current = (product.sku or "").strip()
    if current.upper().startswith("OMA-"):
        raise ValueError("This product already has an Oma system SKU.")
    from app.catalog_models import ProductCatalogItem
    base = f"OMA-{product.id:06d}"
    candidate = base
    suffix = 1
    while (
        Product.query.filter(Product.sku == candidate, Product.id != product.id).first()
        or ProductIdentifier.query.filter_by(normalized_value=normalize_identifier(candidate)).first()
        or ProductCatalogItem.query.filter(
            func.upper(ProductCatalogItem.sku) == normalize_identifier(candidate),
            func.coalesce(ProductCatalogItem.source_product_id, -1) != product.id,
        ).first()
    ):
        suffix += 1
        candidate = f"{base}-{suffix}"
    if current and normalize_identifier(current) != normalize_identifier(candidate):
        _record(
            product, current, status="retired",
            source="generated" if current.upper().startswith("OMA-") else "previous",
        )
    _record(product, candidate, status="active", source="generated")
    product.sku = candidate
    return candidate


def replace_with_supplier_barcode(product, barcode):
    """Make the supplier barcode the active SKU and retain every former SKU as an alias."""
    value = str(barcode or "").strip()
    if not value:
        raise ValueError("Enter or scan a supplier barcode to replace the active SKU.")
    if len(value) > 128:
        raise ValueError("Supplier barcode cannot exceed 128 characters.")
    normalized = normalize_identifier(value)
    owner = ProductIdentifier.query.filter_by(normalized_value=normalized).first()
    if owner is not None and owner.product_id != product.id:
        raise ValueError("This supplier barcode is already assigned to another product.")
    other = Product.query.filter(Product.id != product.id, func.upper(Product.sku) == normalized).first()
    other_barcode = Product.query.filter(Product.id != product.id, func.upper(Product.barcode) == normalized).first()
    from app.catalog_models import ProductCatalogItem
    catalog_conflict = ProductCatalogItem.query.filter(
        func.upper(ProductCatalogItem.sku) == normalized,
        func.coalesce(ProductCatalogItem.source_product_id, -1) != product.id,
    ).first()
    if other is not None or other_barcode is not None or catalog_conflict is not None:
        raise ValueError("This supplier barcode is already assigned to another product or catalog item.")
    old = (product.sku or "").strip()
    if old and normalize_identifier(old) != normalized:
        _record(product, old, status="retired", source="generated" if old.startswith("OMA-") else "previous")
    _record(product, value, status="active", source="supplier")
    product.sku = value
    product.barcode = value
    for catalog_item in ProductCatalogItem.query.filter_by(source_product_id=product.id).all():
        catalog_item.sku = value
        catalog_item.catalog.updated_at = datetime.utcnow()
    return value


def identifier_aliases(product):
    # Query the persisted registry instead of relying on an already-loaded
    # relationship collection, which can be stale when an identifier was
    # added earlier in the same request.
    return [
        row.value for row in ProductIdentifier.query.filter_by(
            product_id=product.id, status="retired"
        ).order_by(ProductIdentifier.id.asc()).all()
    ]
