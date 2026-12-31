"""Persist stock-intake shipping method, rates and cost snapshots."""
from alembic import op
import sqlalchemy as sa

revision = "oma20270113_stock_shipping_cost"
down_revision = "oma20270112_product_barcode"
branch_labels = None
depends_on = None


def upgrade():
    op.add_column("stock_purchase_items", sa.Column("shipping_method", sa.String(length=16), nullable=False, server_default="sea"))
    op.add_column("stock_purchase_items", sa.Column("shipping_weight_kg", sa.Numeric(14, 3), nullable=False, server_default="0"))
    op.add_column("stock_purchase_items", sa.Column("shipping_cbm", sa.Numeric(14, 6), nullable=False, server_default="0"))
    op.add_column("stock_purchase_items", sa.Column("shipping_rate", sa.Numeric(14, 2), nullable=False, server_default="0"))
    op.add_column("stock_purchase_items", sa.Column("packing_rate", sa.Numeric(14, 2), nullable=False, server_default="0"))
    op.add_column("stock_purchase_items", sa.Column("shipping_cost_total", sa.Numeric(14, 2), nullable=False, server_default="0"))
    op.add_column("inventory_lots", sa.Column("shipping_cost_total", sa.Numeric(14, 2), nullable=False, server_default="0"))


def downgrade():
    op.drop_column("inventory_lots", "shipping_cost_total")
    op.drop_column("stock_purchase_items", "shipping_cost_total")
    op.drop_column("stock_purchase_items", "packing_rate")
    op.drop_column("stock_purchase_items", "shipping_rate")
    op.drop_column("stock_purchase_items", "shipping_cbm")
    op.drop_column("stock_purchase_items", "shipping_weight_kg")
    op.drop_column("stock_purchase_items", "shipping_method")
