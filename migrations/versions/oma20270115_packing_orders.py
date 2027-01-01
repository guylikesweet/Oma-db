"""Add stock-intake packing orders and item-level shared expense allocations."""
from alembic import op
import sqlalchemy as sa

revision = "oma20270115_packing_orders"
down_revision = "oma20270114_product_identifiers"
branch_labels = None
depends_on = None


def upgrade():
    op.add_column("stock_purchase_expenses", sa.Column("purchase_item_id", sa.Integer(), nullable=True))
    op.add_column("stock_purchase_expenses", sa.Column("packing_order_expense_id", sa.Integer(), nullable=True))

    op.create_table(
        "packing_orders",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("reference", sa.String(length=32), nullable=False, unique=True),
        sa.Column("name", sa.String(length=160), nullable=False),
        sa.Column("status", sa.String(length=16), nullable=False, server_default="draft"),
        sa.Column("notes", sa.Text(), nullable=True),
        sa.Column("created_by_user_id", sa.Integer(), sa.ForeignKey("users.id", ondelete="SET NULL")),
        sa.Column("created_at", sa.DateTime(), nullable=False, server_default=sa.func.now()),
        sa.Column("updated_at", sa.DateTime(), nullable=False, server_default=sa.func.now()),
        sa.CheckConstraint("status IN ('draft', 'packed')", name="ck_packing_order_status"),
    )
    op.create_index("ix_packing_orders_reference", "packing_orders", ["reference"], unique=True)

    op.create_table(
        "packing_order_purchases",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("packing_order_id", sa.Integer(), sa.ForeignKey("packing_orders.id", ondelete="CASCADE"), nullable=False),
        sa.Column("purchase_id", sa.Integer(), sa.ForeignKey("stock_purchases.id", ondelete="RESTRICT"), nullable=False),
        sa.Column("created_at", sa.DateTime(), nullable=False, server_default=sa.func.now()),
        sa.UniqueConstraint("packing_order_id", "purchase_id", name="uq_packing_order_purchase"),
        sa.UniqueConstraint("purchase_id", name="uq_stock_purchase_packing_order"),
    )
    op.create_index("ix_packing_order_purchases_packing_order_id", "packing_order_purchases", ["packing_order_id"])
    op.create_index("ix_packing_order_purchases_purchase_id", "packing_order_purchases", ["purchase_id"])

    op.create_table(
        "packing_order_sales",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("packing_order_id", sa.Integer(), sa.ForeignKey("packing_orders.id", ondelete="CASCADE"), nullable=False),
        sa.Column("sale_id", sa.Integer(), sa.ForeignKey("sales.id", ondelete="RESTRICT"), nullable=False),
        sa.Column("created_at", sa.DateTime(), nullable=False, server_default=sa.func.now()),
        sa.UniqueConstraint("packing_order_id", "sale_id", name="uq_packing_order_sale"),
        sa.UniqueConstraint("sale_id", name="uq_sale_packing_order"),
    )
    op.create_index("ix_packing_order_sales_packing_order_id", "packing_order_sales", ["packing_order_id"])
    op.create_index("ix_packing_order_sales_sale_id", "packing_order_sales", ["sale_id"])

    op.create_table(
        "packing_order_expenses",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("packing_order_id", sa.Integer(), sa.ForeignKey("packing_orders.id", ondelete="CASCADE"), nullable=False),
        sa.Column("description", sa.String(length=255), nullable=False),
        sa.Column("amount_ngn", sa.Numeric(14, 2), nullable=False),
        sa.Column("allocation_basis", sa.String(length=12), nullable=False),
        sa.Column("funding_source", sa.String(length=16), nullable=False, server_default="business"),
        sa.Column("paid_at", sa.DateTime(), nullable=False, server_default=sa.func.now()),
        sa.Column("created_by_user_id", sa.Integer(), sa.ForeignKey("users.id", ondelete="SET NULL")),
        sa.Column("created_at", sa.DateTime(), nullable=False, server_default=sa.func.now()),
        sa.CheckConstraint("amount_ngn > 0", name="ck_packing_order_expense_positive"),
        sa.CheckConstraint("allocation_basis IN ('weight', 'cbm', 'equal')", name="ck_packing_order_expense_basis"),
        sa.CheckConstraint("funding_source IN ('business', 'other')", name="ck_packing_order_expense_funding"),
    )
    op.create_index("ix_packing_order_expenses_packing_order_id", "packing_order_expenses", ["packing_order_id"])

    op.create_table(
        "packing_order_expense_allocations",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("expense_id", sa.Integer(), sa.ForeignKey("packing_order_expenses.id", ondelete="CASCADE"), nullable=False),
        sa.Column("purchase_item_id", sa.Integer(), sa.ForeignKey("stock_purchase_items.id", ondelete="RESTRICT"), nullable=False),
        sa.Column("amount_ngn", sa.Numeric(14, 2), nullable=False),
        sa.UniqueConstraint("expense_id", "purchase_item_id", name="uq_packing_expense_item"),
        sa.CheckConstraint("amount_ngn >= 0", name="ck_packing_allocation_nonnegative"),
    )
    op.create_index("ix_packing_order_expense_allocations_expense_id", "packing_order_expense_allocations", ["expense_id"])
    op.create_index("ix_packing_order_expense_allocations_purchase_item_id", "packing_order_expense_allocations", ["purchase_item_id"])

    op.create_foreign_key(
        "fk_stock_purchase_expense_item", "stock_purchase_expenses",
        "stock_purchase_items", ["purchase_item_id"], ["id"], ondelete="RESTRICT",
    )
    op.create_foreign_key(
        "fk_stock_purchase_expense_packing_order_expense", "stock_purchase_expenses",
        "packing_order_expenses", ["packing_order_expense_id"], ["id"], ondelete="SET NULL",
    )
    op.create_index("ix_stock_purchase_expenses_purchase_item_id", "stock_purchase_expenses", ["purchase_item_id"])
    op.create_index("ix_stock_purchase_expenses_packing_order_expense_id", "stock_purchase_expenses", ["packing_order_expense_id"])


def downgrade():
    op.drop_index("ix_stock_purchase_expenses_packing_order_expense_id", table_name="stock_purchase_expenses")
    op.drop_index("ix_stock_purchase_expenses_purchase_item_id", table_name="stock_purchase_expenses")
    op.drop_constraint("fk_stock_purchase_expense_packing_order_expense", "stock_purchase_expenses", type_="foreignkey")
    op.drop_constraint("fk_stock_purchase_expense_item", "stock_purchase_expenses", type_="foreignkey")
    op.drop_column("stock_purchase_expenses", "packing_order_expense_id")
    op.drop_column("stock_purchase_expenses", "purchase_item_id")
    op.drop_table("packing_order_expense_allocations")
    op.drop_index("ix_packing_order_sales_sale_id", table_name="packing_order_sales")
    op.drop_index("ix_packing_order_sales_packing_order_id", table_name="packing_order_sales")
    op.drop_table("packing_order_sales")
    op.drop_table("packing_order_expenses")
    op.drop_table("packing_order_purchases")
    op.drop_index("ix_packing_orders_reference", table_name="packing_orders")
    op.drop_table("packing_orders")
