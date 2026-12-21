"""Persist the courier tariff quote captured at parcel preparation time."""
from alembic import op
import sqlalchemy as sa

revision = "oma20261226_delivery_quote"
down_revision = "oma20261225_milestone4_delivery"
branch_labels = None
depends_on = None


def upgrade():
    existing = {column["name"] for column in sa.inspect(op.get_bind()).get_columns("deliveries")}
    if "courier_estimated_charge" not in existing:
        op.add_column("deliveries", sa.Column("courier_estimated_charge", sa.Numeric(12, 2), nullable=True))
    if "courier_chargeable_weight_kg" not in existing:
        op.add_column("deliveries", sa.Column("courier_chargeable_weight_kg", sa.Numeric(10, 3), nullable=True))


def downgrade():
    # Keep historical courier quote snapshots for reconciliation.
    pass
