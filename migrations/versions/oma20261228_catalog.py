"""Create independent Oma product catalog management tables."""
from alembic import op
import sqlalchemy as sa

revision = "oma20261228_catalog"
down_revision = "oma20261221_profit_reversals"
branch_labels = None
depends_on = None


def upgrade():
    op.create_table(
        "product_catalogs",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("slug", sa.String(80), nullable=False, unique=True),
        sa.Column("name", sa.String(180), nullable=False),
        sa.Column("created_at", sa.DateTime(), nullable=False, server_default=sa.func.now()),
        sa.Column("updated_at", sa.DateTime(), nullable=False, server_default=sa.func.now()),
        sa.Column("updated_by_user_id", sa.Integer(), sa.ForeignKey("users.id", ondelete="SET NULL")),
    )
    op.create_table(
        "product_catalog_items",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("catalog_id", sa.Integer(), sa.ForeignKey("product_catalogs.id", ondelete="CASCADE"), nullable=False),
        sa.Column("source_product_id", sa.Integer(), sa.ForeignKey("products.id", ondelete="SET NULL")),
        sa.Column("name", sa.String(255), nullable=False),
        sa.Column("sku", sa.String(100), nullable=False),
        sa.Column("moq", sa.Integer(), nullable=False, server_default="1"),
        sa.Column("description", sa.Text()),
        sa.Column("unit_price", sa.Numeric(12, 2), nullable=False),
        sa.Column("length_cm", sa.Numeric(10, 2), nullable=False),
        sa.Column("width_cm", sa.Numeric(10, 2), nullable=False),
        sa.Column("height_cm", sa.Numeric(10, 2), nullable=False),
        sa.Column("sort_order", sa.Integer(), nullable=False, server_default="0"),
        sa.Column("created_at", sa.DateTime(), nullable=False, server_default=sa.func.now()),
        sa.Column("updated_at", sa.DateTime(), nullable=False, server_default=sa.func.now()),
        sa.UniqueConstraint("catalog_id", "sku", name="uq_product_catalog_item_sku"),
        sa.CheckConstraint("moq >= 1", name="ck_product_catalog_item_moq"),
        sa.CheckConstraint("unit_price >= 0", name="ck_product_catalog_item_price"),
        sa.CheckConstraint("length_cm > 0 AND width_cm > 0 AND height_cm > 0", name="ck_product_catalog_item_dimensions"),
    )
    op.create_index("ix_product_catalog_items_catalog_id", "product_catalog_items", ["catalog_id"])
    op.create_index("ix_product_catalog_items_source_product_id", "product_catalog_items", ["source_product_id"])
    op.create_table(
        "product_catalog_images",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("item_id", sa.Integer(), sa.ForeignKey("product_catalog_items.id", ondelete="CASCADE"), nullable=False),
        sa.Column("image_data", sa.LargeBinary(), nullable=False),
        sa.Column("mimetype", sa.String(50), nullable=False, server_default="image/jpeg"),
        sa.Column("filename", sa.String(255)),
        sa.Column("sort_order", sa.Integer(), nullable=False, server_default="0"),
        sa.Column("is_thumbnail", sa.Boolean(), nullable=False, server_default=sa.false()),
        sa.Column("created_at", sa.DateTime(), nullable=False, server_default=sa.func.now()),
    )
    op.create_index("ix_product_catalog_images_item_id", "product_catalog_images", ["item_id"])
    op.execute("INSERT INTO product_catalogs (slug, name) VALUES ('oma-main', 'Oma Product Catalog')")


def downgrade():
    op.drop_table("product_catalog_images")
    op.drop_table("product_catalog_items")
    op.drop_table("product_catalogs")
