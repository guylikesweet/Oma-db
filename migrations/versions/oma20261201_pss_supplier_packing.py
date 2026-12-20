"""Snapshot supplier and packing costs for Pay Small Small minimums."""
from alembic import op
import sqlalchemy as sa

revision = "oma20261201_pss_supplier_packing"
down_revision = "oma20261129_payment_voids"
branch_labels = None
depends_on = None


def upgrade():
    bind = op.get_bind()
    columns = {column["name"] for column in sa.inspect(bind).get_columns("sale_items")}
    if "supplier_cost" not in columns:
        op.add_column("sale_items", sa.Column("supplier_cost", sa.Numeric(12, 2), nullable=True))
    if "packing_cost" not in columns:
        op.add_column("sale_items", sa.Column("packing_cost", sa.Numeric(12, 2), nullable=True))


def downgrade():
    columns = {column["name"] for column in sa.inspect(op.get_bind()).get_columns("sale_items")}
    if "packing_cost" in columns:
        op.drop_column("sale_items", "packing_cost")
    if "supplier_cost" in columns:
        op.drop_column("sale_items", "supplier_cost")
