"""Add mixed stock/preorder packing-expense allocations and sale recovery total.

Revision ID: oma20270119_mixed_packing_costs
Revises: oma20270118_packing_order_sales
"""
from alembic import op
import sqlalchemy as sa
from sqlalchemy import inspect

revision = "oma20270119_mixed_packing_costs"
down_revision = "oma20270118_packing_order_sales"
branch_labels = None
depends_on = None


def upgrade():
    bind = op.get_bind()
    inspector = inspect(bind)

    if inspector.has_table("sales"):
        columns = {column["name"] for column in inspector.get_columns("sales")}
        if "actual_packing_cost" not in columns:
            op.add_column(
                "sales",
                sa.Column("actual_packing_cost", sa.Numeric(12, 2), nullable=False, server_default="0"),
            )

    if inspector.has_table("packing_order_expense_allocations"):
        columns = {column["name"] for column in inspector.get_columns("packing_order_expense_allocations")}
        with op.batch_alter_table("packing_order_expense_allocations") as batch:
            if "purchase_item_id" in columns:
                batch.alter_column("purchase_item_id", existing_type=sa.Integer(), nullable=True)
            if "sale_item_id" not in columns:
                batch.add_column(sa.Column("sale_item_id", sa.Integer(), nullable=True))
                batch.create_foreign_key(
                    "fk_packing_allocation_sale_item",
                    "sale_items", ["sale_item_id"], ["id"], ondelete="RESTRICT",
                )
                batch.create_index("ix_packing_order_expense_allocations_sale_item_id", ["sale_item_id"])
                batch.create_unique_constraint("uq_packing_expense_sale_item", ["expense_id", "sale_item_id"])
            checks = {item.get("name") for item in inspector.get_check_constraints("packing_order_expense_allocations")}
            if "ck_packing_allocation_one_content" not in checks:
                batch.create_check_constraint(
                    "ck_packing_allocation_one_content",
                    "(purchase_item_id IS NOT NULL AND sale_item_id IS NULL) OR "
                    "(purchase_item_id IS NULL AND sale_item_id IS NOT NULL)",
                )


def downgrade():
    bind = op.get_bind()
    inspector = inspect(bind)
    if inspector.has_table("packing_order_expense_allocations"):
        columns = {column["name"] for column in inspector.get_columns("packing_order_expense_allocations")}
        if "sale_item_id" in columns:
            with op.batch_alter_table("packing_order_expense_allocations") as batch:
                batch.drop_constraint("ck_packing_allocation_one_content", type_="check")
                batch.drop_constraint("uq_packing_expense_sale_item", type_="unique")
                batch.drop_index("ix_packing_order_expense_allocations_sale_item_id")
                batch.drop_constraint("fk_packing_allocation_sale_item", type_="foreignkey")
                batch.drop_column("sale_item_id")
                batch.alter_column("purchase_item_id", existing_type=sa.Integer(), nullable=False)
    if inspector.has_table("sales"):
        columns = {column["name"] for column in inspector.get_columns("sales")}
        if "actual_packing_cost" in columns:
            op.drop_column("sales", "actual_packing_cost")
