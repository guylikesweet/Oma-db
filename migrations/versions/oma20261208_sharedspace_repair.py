"""Repair shared-space shipping columns if the earlier revision was stamped only."""
from alembic import op
import sqlalchemy as sa

revision = "oma20261208_sharedspace_repair"
down_revision = "oma20261208_annie_private"
branch_labels = None
depends_on = None


def _add_missing(table, definitions):
    bind = op.get_bind()
    existing = {column["name"] for column in sa.inspect(bind).get_columns(table)}
    for name, column in definitions:
        if name not in existing:
            op.add_column(table, column)


def upgrade():
    _add_missing("sales", [
        ("shipping_cost_before_discount", sa.Column(
            "shipping_cost_before_discount", sa.Numeric(12, 2), nullable=True
        )),
        ("shipping_discount_amount", sa.Column(
            "shipping_discount_amount", sa.Numeric(12, 2),
            nullable=False, server_default="0"
        )),
    ])
    _add_missing("sale_items", [
        ("shared_space_eligible", sa.Column(
            "shared_space_eligible", sa.Boolean(), nullable=False, server_default=sa.false()
        )),
        ("shared_space_discount_percent", sa.Column(
            "shared_space_discount_percent", sa.Numeric(5, 2), nullable=True
        )),
        ("shipping_cost_before_discount", sa.Column(
            "shipping_cost_before_discount", sa.Numeric(12, 2), nullable=True
        )),
        ("shipping_discount_amount", sa.Column(
            "shipping_discount_amount", sa.Numeric(12, 2),
            nullable=False, server_default="0"
        )),
        ("actual_shipping_cost", sa.Column(
            "actual_shipping_cost", sa.Numeric(12, 2), nullable=True
        )),
    ])


def downgrade():
    # Deliberately retain these data-bearing snapshot columns. Removing them
    # would erase shipping audit information and break older application code.
    pass
