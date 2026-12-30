"""Persist handler evidence for shared-space freight discounts."""
from alembic import op
import sqlalchemy as sa

revision = "oma20261230_sharedspace_approval"
down_revision = "oma20270109_profit_stages"
branch_labels = None
depends_on = None


def upgrade():
    op.add_column(
        "sale_items",
        sa.Column("shared_space_usable_space_percent", sa.Numeric(5, 2), nullable=True),
    )
    op.add_column(
        "sale_items",
        sa.Column("shared_space_discount_reason", sa.String(500), nullable=True),
    )


def downgrade():
    op.drop_column("sale_items", "shared_space_discount_reason")
    op.drop_column("sale_items", "shared_space_usable_space_percent")
