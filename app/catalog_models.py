"""Independent, presentation-ready product catalog data and saved PDF versions."""
from datetime import datetime

from sqlalchemy.orm import deferred

from app import db


class ProductCatalog(db.Model):
    __tablename__ = "product_catalogs"

    id = db.Column(db.Integer, primary_key=True)
    slug = db.Column(db.String(80), nullable=False, unique=True, default="oma-main")
    name = db.Column(db.String(180), nullable=False, default="Oma Product Catalog")
    tagline = db.Column(db.String(240), nullable=False, default="Making trading and financing easier.")
    about_text = db.Column(db.Text, nullable=False, default=(
        "Oma Group is building a connected trading ecosystem for Nigerian businesses. "
        "OmaBuy is our B2B trading platform, created to make product sourcing, trade and "
        "financing easier. We bring together clear product information and practical "
        "business support so entrepreneurs can make informed purchasing decisions and grow."
    ))
    contact_email = db.Column(db.String(180))
    website = db.Column(db.String(240))
    next_pdf_version = db.Column(db.Integer, nullable=False, default=1, server_default="1")
    created_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow)
    updated_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow)
    updated_by_user_id = db.Column(db.Integer, db.ForeignKey("users.id", ondelete="SET NULL"))
    items = db.relationship(
        "ProductCatalogItem", back_populates="catalog", lazy="selectin",
        cascade="all, delete-orphan", order_by="ProductCatalogItem.sort_order",
    )
    pdf_versions = db.relationship(
        "ProductCatalogPdf", back_populates="catalog", lazy="dynamic",
        cascade="all, delete-orphan", order_by="ProductCatalogPdf.id.desc()",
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
    image_data = deferred(db.Column(db.LargeBinary, nullable=False))
    mimetype = db.Column(db.String(50), nullable=False, default="image/jpeg")
    filename = db.Column(db.String(255))
    sort_order = db.Column(db.Integer, nullable=False, default=0)
    is_thumbnail = db.Column(db.Boolean, nullable=False, default=False, server_default="false")
    created_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow)

    item = db.relationship("ProductCatalogItem", back_populates="images")


class ProductCatalogPdf(db.Model):
    """Durable generated PDF archive; the newest ten versions are retained."""
    __tablename__ = "product_catalog_pdfs"
    __table_args__ = (
        db.UniqueConstraint("catalog_id", "version", name="uq_product_catalog_pdf_version"),
    )

    id = db.Column(db.Integer, primary_key=True)
    catalog_id = db.Column(db.Integer, db.ForeignKey("product_catalogs.id", ondelete="CASCADE"), nullable=False, index=True)
    version = db.Column(db.Integer, nullable=False)
    filename = db.Column(db.String(255), nullable=False)
    pdf_data = deferred(db.Column(db.LargeBinary, nullable=False))
    file_size_bytes = db.Column(db.Integer, nullable=False)
    item_count = db.Column(db.Integer, nullable=False)
    valid_as_of = db.Column(db.Date, nullable=False)
    catalog_updated_at = db.Column(db.DateTime, nullable=False)
    settings_updated_at = db.Column(db.DateTime, nullable=False)
    sha256 = db.Column(db.String(64), nullable=False)
    generated_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow, index=True)
    generated_by_user_id = db.Column(db.Integer, db.ForeignKey("users.id", ondelete="SET NULL"))

    catalog = db.relationship("ProductCatalog", back_populates="pdf_versions")
