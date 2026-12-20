"""Persist volume and actual-weight shipping estimate components."""
from alembic import op
import sqlalchemy as sa

revision = "oma20261220_shipping_components"
down_revision = "oma20261208_delivery_history"
branch_labels = None
depends_on = None


def _add_missing(table, columns):
    bind = op.get_bind()
    existing = {column["name"] for column in sa.inspect(bind).get_columns(table)}
    for name, column in columns:
        if name not in existing:
            op.add_column(table, column)


def upgrade():
    _add_missing("sales", [
        ("estimated_shipping_sea_volume", sa.Column("estimated_shipping_sea_volume", sa.Numeric(12, 2), nullable=True)),
        ("estimated_shipping_sea_weight", sa.Column("estimated_shipping_sea_weight", sa.Numeric(12, 2), nullable=True)),
        ("estimated_shipping_air_volume", sa.Column("estimated_shipping_air_volume", sa.Numeric(12, 2), nullable=True)),
        ("estimated_shipping_air_weight", sa.Column("estimated_shipping_air_weight", sa.Numeric(12, 2), nullable=True)),
        ("actual_shipping_volume_cost", sa.Column("actual_shipping_volume_cost", sa.Numeric(12, 2), nullable=True)),
        ("actual_shipping_weight_cost", sa.Column("actual_shipping_weight_cost", sa.Numeric(12, 2), nullable=True)),
    ])
    _add_missing("sale_items", [
        ("line_shipping_volume_estimate_sea", sa.Column("line_shipping_volume_estimate_sea", sa.Numeric(12, 2), nullable=True)),
        ("line_shipping_volume_estimate_air", sa.Column("line_shipping_volume_estimate_air", sa.Numeric(12, 2), nullable=True)),
        ("line_shipping_weight_estimate", sa.Column("line_shipping_weight_estimate", sa.Numeric(12, 2), nullable=True)),
    ])


def downgrade():
    # Retain financial snapshots on downgrade to avoid destroying audit data.
    pass
