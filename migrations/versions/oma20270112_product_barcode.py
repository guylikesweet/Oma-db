"""Add a distinct, unique barcode to products."""
from alembic import op
import sqlalchemy as sa

revision = "oma20270112_product_barcode"
down_revision = "oma20270111_merge"
branch_labels = None
depends_on = None


def upgrade():
    op.add_column("products", sa.Column("barcode", sa.String(length=128), nullable=True))
    op.create_index("ix_products_barcode", "products", ["barcode"], unique=True)


def downgrade():
    op.drop_index("ix_products_barcode", table_name="products")
    op.drop_column("products", "barcode")
