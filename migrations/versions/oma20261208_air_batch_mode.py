"""Allow shipment batches to distinguish Normal and Express Air."""
from alembic import op
import sqlalchemy as sa

revision = "oma20261208_air_batch_mode"
down_revision = "oma20261208_air_rate_types"
branch_labels = None
depends_on = None


def upgrade():
    op.alter_column(
        "shipment_batches",
        "transport_mode",
        existing_type=sa.String(length=10),
        type_=sa.String(length=20),
        existing_nullable=False,
    )


def downgrade():
    op.execute("UPDATE shipment_batches SET transport_mode='air' WHERE transport_mode='air_express'")
    op.alter_column(
        "shipment_batches",
        "transport_mode",
        existing_type=sa.String(length=20),
        type_=sa.String(length=10),
        existing_nullable=False,
    )
