"""Add durable product identifier history and backfill active SKUs."""
from datetime import datetime

from alembic import op
import sqlalchemy as sa

revision = "oma20270114_product_identifiers"
down_revision = "oma20270113_stock_shipping_cost"
branch_labels = None
depends_on = None


def _normalized(value):
    return " ".join(str(value or "").strip().split()).upper()


def upgrade():
    op.alter_column("products", "sku", existing_type=sa.String(length=100), type_=sa.String(length=128), existing_nullable=True)
    op.alter_column("product_catalog_items", "sku", existing_type=sa.String(length=100), type_=sa.String(length=128), existing_nullable=False)
    op.create_table(
        "product_identifiers",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("product_id", sa.Integer(), sa.ForeignKey("products.id", ondelete="CASCADE"), nullable=False),
        sa.Column("value", sa.String(length=128), nullable=False),
        sa.Column("normalized_value", sa.String(length=128), nullable=False),
        sa.Column("status", sa.String(length=12), nullable=False, server_default="active"),
        sa.Column("source", sa.String(length=20), nullable=False, server_default="generated"),
        sa.Column("created_at", sa.DateTime(), nullable=False, server_default=sa.func.now()),
        sa.Column("retired_at", sa.DateTime(), nullable=True),
        sa.UniqueConstraint("normalized_value", name="uq_product_identifier_normalized_value"),
        sa.CheckConstraint("status IN ('active', 'retired')", name="ck_product_identifier_status"),
    )
    op.create_index("ix_product_identifiers_product_id", "product_identifiers", ["product_id"])
    op.create_index("ix_product_identifiers_product_status", "product_identifiers", ["product_id", "status"])

    bind = op.get_bind()
    products = sa.Table("products", sa.MetaData(), autoload_with=bind)
    identifiers = sa.Table("product_identifiers", sa.MetaData(), autoload_with=bind)
    seen = {}
    now = datetime.utcnow()
    rows = list(bind.execute(sa.select(products.c.id, products.c.sku, products.c.barcode).order_by(products.c.id)).mappings())
    reserved = {
        _normalized(value)
        for row in rows
        for value in (row["sku"], row["barcode"])
        if value and str(value).strip()
    }
    for row in rows:
        product_id = row["id"]
        old_sku = (row["sku"] or "").strip()
        barcode = (row["barcode"] or "").strip()
        if barcode or old_sku:
            active = barcode or old_sku
        else:
            base = f"OMA-{product_id:06d}"
            active = base
            suffix = 1
            while _normalized(active) in reserved or _normalized(active) in seen:
                suffix += 1
                active = f"{base}-{suffix}"
            reserved.add(_normalized(active))
        values = []
        if old_sku and _normalized(old_sku) != _normalized(active):
            values.append((old_sku, "retired", "generated" if old_sku.startswith("OMA-") else "previous"))
        values.append((active, "active", "supplier" if barcode else "legacy" if old_sku else "generated"))
        for value, status, source in values:
            normalized = _normalized(value)
            previous = seen.get(normalized)
            if previous is not None and previous != product_id:
                raise RuntimeError(
                    "Cannot migrate product identifiers: the identifier "
                    f"{value!r} is already associated with product {previous} and also appears on product {product_id}. "
                    "Resolve this identifier collision before retrying the migration."
                )
            seen[normalized] = product_id
            bind.execute(identifiers.insert().values(
                product_id=product_id, value=value, normalized_value=normalized,
                status=status, source=source, created_at=now,
                retired_at=now if status == "retired" else None,
            ))
        bind.execute(products.update().where(products.c.id == product_id).values(sku=active))


def downgrade():
    op.drop_index("ix_product_identifiers_product_status", table_name="product_identifiers")
    op.drop_index("ix_product_identifiers_product_id", table_name="product_identifiers")
    op.drop_table("product_identifiers")
    op.alter_column("product_catalog_items", "sku", existing_type=sa.String(length=128), type_=sa.String(length=100), existing_nullable=False)
    op.alter_column("products", "sku", existing_type=sa.String(length=128), type_=sa.String(length=100), existing_nullable=True)
