"""Restore preorder links for packing orders on databases stamped before they were added.

The original packing-order revision was already deployed before preorder-sale
membership was introduced. Changing an applied revision does not rerun it, so
this forward-only repair creates the missing association table safely.
"""
from alembic import op
import sqlalchemy as sa
from sqlalchemy import inspect


revision = "oma20270118_packing_order_sales"
down_revision = "oma20270117_product_thumbs"
branch_labels = None
depends_on = None


def upgrade():
    bind = op.get_bind()
    inspector = inspect(bind)
    if not inspector.has_table("packing_order_sales"):
        op.create_table(
            "packing_order_sales",
            sa.Column("id", sa.Integer(), primary_key=True),
            sa.Column(
                "packing_order_id",
                sa.Integer(),
                sa.ForeignKey("packing_orders.id", ondelete="CASCADE"),
                nullable=False,
            ),
            sa.Column(
                "sale_id",
                sa.Integer(),
                sa.ForeignKey("sales.id", ondelete="RESTRICT"),
                nullable=False,
            ),
            sa.Column(
                "created_at",
                sa.DateTime(),
                nullable=False,
                server_default=sa.func.now(),
            ),
            sa.UniqueConstraint(
                "packing_order_id", "sale_id", name="uq_packing_order_sale"
            ),
            sa.UniqueConstraint("sale_id", name="uq_sale_packing_order"),
        )

    inspector = inspect(bind)
    indexes = {item["name"] for item in inspector.get_indexes("packing_order_sales")}
    if "ix_packing_order_sales_packing_order_id" not in indexes:
        op.create_index(
            "ix_packing_order_sales_packing_order_id",
            "packing_order_sales",
            ["packing_order_id"],
        )
    if "ix_packing_order_sales_sale_id" not in indexes:
        op.create_index(
            "ix_packing_order_sales_sale_id",
            "packing_order_sales",
            ["sale_id"],
        )


def downgrade():
    op.drop_index(
        "ix_packing_order_sales_sale_id", table_name="packing_order_sales"
    )
    op.drop_index(
        "ix_packing_order_sales_packing_order_id", table_name="packing_order_sales"
    )
    op.drop_table("packing_order_sales")
