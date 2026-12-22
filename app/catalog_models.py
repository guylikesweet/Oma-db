"""Independent, presentation-ready product catalog data.

Catalog values are deliberately snapshots: editing a catalog item never writes
back to the inventory Product row. Image bytes are kept with the catalog item
so its marketing photography is independent of stock-photo changes.
"""
from datetime import datetime

from app import db


class ProductCatalog(db.Model):
    __tablename__ = "product_catalogs"

    id = db.Column(db.Integer, primary_key=True)
    slug = db.Column(db.String(80), nullable=False, unique=True, default="oma-main")
    name = db.Column(db.String(180), nullable=False, default="Oma Product Catalog")
    created_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow)
    updated_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow, onupdate=datetime.utcnow)
    updated_by_user_id = db.Column(db.Integer, db.ForeignKey("users.id", ondelete="SET NULL"))
    items = db.relationship(
        "ProductCatalogItem", back_populates="catalog", lazy="selectin",
        cascade="all, delete-orphan", order_by="ProductCatalogItem.sort_order",
    )


class ProductCatalogItem(db.Model):
    __tablename__ = "product_catalog_items"
    __table_args__ = (
        db.UniqueConstraint("catalog_id", "sku", name="uq_product_catalog_item_sku"),
        db.CheckConstraint("moq >= 1", name="ck_product_catalog_item_moq"),
        db.CheckConstraint("unit_price >= 0", name="ck_product_catalog_item_price"),
        db.CheckConstraint("length_cm > 0 AND width_cm > 0 AND height_cm > 0", name="ck_product_catalog_item_dimensions"),
    )

    id = db.Column(db.Integer, primary_key=True)
    catalog_id = db.Column(db.Integer, db.ForeignKey("product_catalogs.id", ondelete="CASCADE"), nullable=False, index=True)
    source_product_id = db.Column(db.Integer, db.ForeignKey("products.id", ondelete="SET NULL"), nullable=True, index=True)
    name = db.Column(db.String(255), nullable=False)
    sku = db.Column(db.String(100), nullable=False)
    moq = db.Column(db.Integer, nullable=False, default=1)
    description = db.Column(db.Text)
    unit_price = db.Column(db.Numeric(12, 2), nullable=False)
    length_cm = db.Column(db.Numeric(10, 2), nullable=False)
    width_cm = db.Column(db.Numeric(10, 2), nullable=False)
    height_cm = db.Column(db.Numeric(10, 2), nullable=False)
    sort_order = db.Column(db.Integer, nullable=False, default=0)
    created_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow)
    updated_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow, onupdate=datetime.utcnow)

    catalog = db.relationship("ProductCatalog", back_populates="items")
    images = db.relationship(
        "ProductCatalogImage", back_populates="item", lazy="selectin",
        cascade="all, delete-orphan", order_by="ProductCatalogImage.sort_order",
    )


class ProductCatalogImage(db.Model):
    __tablename__ = "product_catalog_images"

    id = db.Column(db.Integer, primary_key=True)
    item_id = db.Column(db.Integer, db.ForeignKey("product_catalog_items.id", ondelete="CASCADE"), nullable=False, index=True)
    image_data = db.Column(db.LargeBinary, nullable=False)
    mimetype = db.Column(db.String(50), nullable=False, default="image/jpeg")
    filename = db.Column(db.String(255))
    sort_order = db.Column(db.Integer, nullable=False, default=0)
    is_thumbnail = db.Column(db.Boolean, nullable=False, default=False, server_default="false")
    created_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow)

    item = db.relationship("ProductCatalogItem", back_populates="images")
