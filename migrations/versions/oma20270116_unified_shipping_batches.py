"""Add unified stock-intake and preorder shipment batches."""
from alembic import op
import sqlalchemy as sa

revision = "oma20270116_unified_shipping_batches"
down_revision = "oma20270115_packing_orders"
branch_labels = None
depends_on = None


def upgrade():
    op.add_column(
        "stock_purchases",
        sa.Column("shipment_batch_id", sa.Integer(), nullable=True),
    )
    op.create_foreign_key(
        "fk_stock_purchases_shipment_batch",
        "stock_purchases", "shipment_batches",
        ["shipment_batch_id"], ["id"], ondelete="RESTRICT",
    )
    op.create_index(
        "ix_stock_purchases_shipment_batch_id",
        "stock_purchases", ["shipment_batch_id"],
    )

    op.add_column(
        "stock_purchase_items",
        sa.Column("batch_freight_pending", sa.Boolean(), nullable=False, server_default=sa.false()),
    )
    op.add_column(
        "stock_purchase_items",
        sa.Column("batch_freight_rate", sa.Numeric(14, 2), nullable=False, server_default="0"),
    )
    op.add_column(
        "stock_purchase_items",
        sa.Column("batch_freight_cost_total", sa.Numeric(14, 2), nullable=False, server_default="0"),
    )
    op.add_column(
        "stock_purchase_items",
        sa.Column("batch_freight_recorded_at", sa.DateTime(), nullable=True),
    )


def downgrade():
    op.drop_column("stock_purchase_items", "batch_freight_recorded_at")
    op.drop_column("stock_purchase_items", "batch_freight_cost_total")
    op.drop_column("stock_purchase_items", "batch_freight_rate")
    op.drop_column("stock_purchase_items", "batch_freight_pending")
    op.drop_index("ix_stock_purchases_shipment_batch_id", table_name="stock_purchases")
    op.drop_constraint("fk_stock_purchases_shipment_batch", "stock_purchases", type_="foreignkey")
    op.drop_column("stock_purchases", "shipment_batch_id")
