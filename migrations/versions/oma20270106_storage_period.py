"""Track actual storage invoice periods so charges stop at sale-ready."""
from alembic import op
import sqlalchemy as sa

revision = "oma20270106_storage_period"
down_revision = "oma20270105_target_margin"
branch_labels = None
depends_on = None


def upgrade():
    op.add_column("stock_purchase_expenses", sa.Column("service_from", sa.Date(), nullable=True))
    op.add_column("stock_purchase_expenses", sa.Column("service_to", sa.Date(), nullable=True))


def downgrade():
    op.drop_column("stock_purchase_expenses", "service_to")
    op.drop_column("stock_purchase_expenses", "service_from")
