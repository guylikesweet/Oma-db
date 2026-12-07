"""Add per-item shared-space shipping discount snapshots."""
from alembic import op
import sqlalchemy as sa

revision = "oma20261207_shared_space_shipping"
down_revision = "oma20261201_pss_supplier_packing"
branch_labels = None
depends_on = None


def upgrade():
    bind = op.get_bind()
    sale_columns = {c["name"] for c in sa.inspect(bind).get_columns("sales")}
    item_columns = {c["name"] for c in sa.inspect(bind).get_columns("sale_items")}
    if "shipping_cost_before_discount" not in sale_columns:
        op.add_column("sales", sa.Column("shipping_cost_before_discount", sa.Numeric(12, 2), nullable=True))
    if "shipping_discount_amount" not in sale_columns:
        op.add_column("sales", sa.Column("shipping_discount_amount", sa.Numeric(12, 2), nullable=False, server_default="0"))
    additions = [
        ("shared_space_eligible", sa.Boolean(), False, "false"),
        ("shared_space_discount_percent", sa.Numeric(5, 2), True, None),
        ("shipping_cost_before_discount", sa.Numeric(12, 2), True, None),
        ("shipping_discount_amount", sa.Numeric(12, 2), False, "0"),
        ("actual_shipping_cost", sa.Numeric(12, 2), True, None),
    ]
    for name, typ, nullable, default in additions:
        if name not in item_columns:
            op.add_column("sale_items", sa.Column(name, typ, nullable=nullable, server_default=default))


def downgrade():
    for name in ("actual_shipping_cost", "shipping_discount_amount", "shipping_cost_before_discount", "shared_space_discount_percent", "shared_space_eligible"):
        op.drop_column("sale_items", name)
    op.drop_column("sales", "shipping_discount_amount")
    op.drop_column("sales", "shipping_cost_before_discount")
