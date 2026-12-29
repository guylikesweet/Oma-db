"""Track FIFO cost layers removed by manual stock adjustments."""
from alembic import op
import sqlalchemy as sa

revision = "oma20270107_lot_adjustments"
down_revision = "oma20270106_storage_period"
branch_labels = None
depends_on = None


def upgrade():
    op.create_table(
        "inventory_lot_adjustments",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("inventory_lot_id", sa.Integer(), sa.ForeignKey("inventory_lots.id", ondelete="RESTRICT"), nullable=False),
        sa.Column("product_id", sa.Integer(), sa.ForeignKey("products.id", ondelete="RESTRICT"), nullable=False),
        sa.Column("quantity_removed", sa.Integer(), nullable=False),
        sa.Column("unit_cost_snapshot", sa.Numeric(14, 2), nullable=False),
        sa.Column("reason", sa.String(500), nullable=False),
        sa.Column("created_by_user_id", sa.Integer(), sa.ForeignKey("users.id", ondelete="SET NULL")),
        sa.Column("created_at", sa.DateTime(), nullable=False),
        sa.CheckConstraint("quantity_removed > 0", name="ck_inventory_lot_adjustment_quantity"),
    )
    op.create_index("ix_inventory_lot_adjustments_inventory_lot_id", "inventory_lot_adjustments", ["inventory_lot_id"])
    op.create_index("ix_inventory_lot_adjustments_product_id", "inventory_lot_adjustments", ["product_id"])


def downgrade():
    op.drop_table("inventory_lot_adjustments")
