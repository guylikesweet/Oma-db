"""Preserve legacy unit-cost baselines for mixed inventory costing."""
from alembic import op
import sqlalchemy as sa

revision = "oma20270114_legacy_cost_snapshots"
down_revision = "oma20270113_stock_shipping_cost"
branch_labels = None
depends_on = None


def upgrade():
    op.add_column("products", sa.Column("legacy_cost_snapshot", sa.Numeric(12, 2), nullable=True))
    op.add_column("products", sa.Column("legacy_supplier_cost_snapshot", sa.Numeric(12, 2), nullable=True))
    op.add_column("products", sa.Column("legacy_inbound_shipping_cost_snapshot", sa.Numeric(12, 2), nullable=True))


def downgrade():
    op.drop_column("products", "legacy_inbound_shipping_cost_snapshot")
    op.drop_column("products", "legacy_supplier_cost_snapshot")
    op.drop_column("products", "legacy_cost_snapshot")
