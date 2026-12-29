"""Persist target gross margin separately from legacy markup."""
from alembic import op
import sqlalchemy as sa

revision = "oma20270105_target_margin"
down_revision = "oma20270104_stock_costing"
branch_labels = None
depends_on = None


def upgrade():
    op.add_column("products", sa.Column("target_margin_percent", sa.Numeric(8, 2), nullable=True))


def downgrade():
    op.drop_column("products", "target_margin_percent")
