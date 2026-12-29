"""Add progressive stock purchasing and FIFO inventory cost layers."""
from alembic import op
import sqlalchemy as sa

revision = "oma20270104_stock_costing"
down_revision = "oma20270103_custom_pre"
branch_labels = None
depends_on = None


def upgrade():
    op.create_table(
        "stock_purchases",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("reference", sa.String(32), nullable=False, unique=True),
        sa.Column("supplier_name", sa.String(255), nullable=False),
        sa.Column("supplier_phone", sa.String(80)),
        sa.Column("purchase_date", sa.Date(), nullable=False),
        sa.Column("currency", sa.String(8), nullable=False, server_default="CNY"),
        sa.Column("exchange_rate", sa.Numeric(14, 6), nullable=False, server_default="1"),
        sa.Column("capital_rate_percent", sa.Numeric(8, 4), nullable=False, server_default="0"),
        sa.Column("storage_mode", sa.String(16), nullable=False, server_default="actual"),
        sa.Column("status", sa.String(24), nullable=False, server_default="draft"),
        sa.Column("notes", sa.Text()),
        sa.Column("created_by_user_id", sa.Integer(), sa.ForeignKey("users.id", ondelete="SET NULL")),
        sa.Column("created_at", sa.DateTime(), nullable=False),
        sa.Column("updated_at", sa.DateTime(), nullable=False),
        sa.CheckConstraint("capital_rate_percent >= 0", name="ck_stock_purchase_capital_rate"),
    )
    op.create_index("ix_stock_purchases_reference", "stock_purchases", ["reference"], unique=True)
    op.create_index("ix_stock_purchases_status", "stock_purchases", ["status"])
    op.create_table(
        "stock_purchase_items",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("purchase_id", sa.Integer(), sa.ForeignKey("stock_purchases.id", ondelete="CASCADE"), nullable=False),
        sa.Column("product_id", sa.Integer(), sa.ForeignKey("products.id", ondelete="RESTRICT"), nullable=False),
        sa.Column("product_name_snapshot", sa.String(255), nullable=False),
        sa.Column("quantity_ordered", sa.Integer(), nullable=False),
        sa.Column("supplier_unit_cost", sa.Numeric(14, 4), nullable=False),
        sa.Column("storage_rate_per_cbm_day", sa.Numeric(14, 4), nullable=False, server_default="0"),
        sa.Column("storage_grace_days", sa.Integer(), nullable=False, server_default="0"),
        sa.Column("created_at", sa.DateTime(), nullable=False),
        sa.CheckConstraint("quantity_ordered > 0", name="ck_stock_item_ordered_positive"),
        sa.CheckConstraint("supplier_unit_cost >= 0", name="ck_stock_item_cost_nonnegative"),
    )
    op.create_index("ix_stock_purchase_items_purchase_id", "stock_purchase_items", ["purchase_id"])
    op.create_index("ix_stock_purchase_items_product_id", "stock_purchase_items", ["product_id"])
    op.create_table(
        "stock_purchase_payments",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("purchase_id", sa.Integer(), sa.ForeignKey("stock_purchases.id", ondelete="CASCADE"), nullable=False),
        sa.Column("amount_original", sa.Numeric(14, 2), nullable=False),
        sa.Column("currency", sa.String(8), nullable=False),
        sa.Column("exchange_rate", sa.Numeric(14, 6), nullable=False),
        sa.Column("amount_ngn", sa.Numeric(14, 2), nullable=False),
        sa.Column("funding_source", sa.String(16), nullable=False, server_default="business"),
        sa.Column("payment_method", sa.String(32), nullable=False, server_default="bank_transfer"),
        sa.Column("transaction_reference", sa.String(160)),
        sa.Column("paid_at", sa.DateTime(), nullable=False),
        sa.Column("note", sa.String(500)),
        sa.Column("created_by_user_id", sa.Integer(), sa.ForeignKey("users.id", ondelete="SET NULL")),
        sa.Column("created_at", sa.DateTime(), nullable=False),
        sa.CheckConstraint("amount_ngn > 0", name="ck_stock_payment_amount_positive"),
        sa.CheckConstraint("funding_source IN ('business', 'other')", name="ck_stock_payment_funding_source"),
    )
    op.create_index("ix_stock_purchase_payments_purchase_id", "stock_purchase_payments", ["purchase_id"])
    op.create_table(
        "stock_purchase_expenses",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("purchase_id", sa.Integer(), sa.ForeignKey("stock_purchases.id", ondelete="CASCADE"), nullable=False),
        sa.Column("category", sa.String(32), nullable=False),
        sa.Column("description", sa.String(255)),
        sa.Column("amount_original", sa.Numeric(14, 2), nullable=False),
        sa.Column("currency", sa.String(8), nullable=False),
        sa.Column("exchange_rate", sa.Numeric(14, 6), nullable=False),
        sa.Column("amount_ngn", sa.Numeric(14, 2), nullable=False),
        sa.Column("funding_source", sa.String(16), nullable=False, server_default="business"),
        sa.Column("paid_at", sa.DateTime(), nullable=False),
        sa.Column("created_by_user_id", sa.Integer(), sa.ForeignKey("users.id", ondelete="SET NULL")),
        sa.Column("created_at", sa.DateTime(), nullable=False),
        sa.CheckConstraint("amount_ngn > 0", name="ck_stock_expense_amount_positive"),
        sa.CheckConstraint("funding_source IN ('business', 'other')", name="ck_stock_expense_funding_source"),
    )
    op.create_index("ix_stock_purchase_expenses_purchase_id", "stock_purchase_expenses", ["purchase_id"])
    op.create_table(
        "stock_receipts",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("purchase_id", sa.Integer(), sa.ForeignKey("stock_purchases.id", ondelete="CASCADE"), nullable=False),
        sa.Column("purchase_item_id", sa.Integer(), sa.ForeignKey("stock_purchase_items.id", ondelete="RESTRICT"), nullable=False),
        sa.Column("quantity_received", sa.Integer(), nullable=False),
        sa.Column("quantity_damaged", sa.Integer(), nullable=False, server_default="0"),
        sa.Column("quantity_sale_ready", sa.Integer(), nullable=False, server_default="0"),
        sa.Column("arrived_at", sa.DateTime(), nullable=False),
        sa.Column("warehouse_reference", sa.String(160)),
        sa.Column("note", sa.String(500)),
        sa.Column("created_by_user_id", sa.Integer(), sa.ForeignKey("users.id", ondelete="SET NULL")),
        sa.Column("created_at", sa.DateTime(), nullable=False),
        sa.CheckConstraint("quantity_received > 0", name="ck_stock_receipt_received_positive"),
        sa.CheckConstraint("quantity_damaged >= 0 AND quantity_damaged <= quantity_received", name="ck_stock_receipt_damaged_range"),
        sa.CheckConstraint("quantity_sale_ready >= 0 AND quantity_sale_ready <= quantity_received - quantity_damaged", name="ck_stock_receipt_ready_range"),
    )
    op.create_index("ix_stock_receipts_purchase_id", "stock_receipts", ["purchase_id"])
    op.create_index("ix_stock_receipts_purchase_item_id", "stock_receipts", ["purchase_item_id"])
    op.create_table(
        "inventory_lots",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("purchase_id", sa.Integer(), sa.ForeignKey("stock_purchases.id", ondelete="RESTRICT"), nullable=False),
        sa.Column("purchase_item_id", sa.Integer(), sa.ForeignKey("stock_purchase_items.id", ondelete="RESTRICT"), nullable=False),
        sa.Column("receipt_id", sa.Integer(), sa.ForeignKey("stock_receipts.id", ondelete="RESTRICT"), nullable=False),
        sa.Column("product_id", sa.Integer(), sa.ForeignKey("products.id", ondelete="RESTRICT"), nullable=False),
        sa.Column("received_quantity", sa.Integer(), nullable=False),
        sa.Column("remaining_quantity", sa.Integer(), nullable=False),
        sa.Column("received_at", sa.DateTime(), nullable=False),
        sa.Column("sale_ready_at", sa.DateTime(), nullable=False),
        sa.Column("supplier_cost_total", sa.Numeric(14, 2), nullable=False, server_default="0"),
        sa.Column("allocated_expense_total", sa.Numeric(14, 2), nullable=False, server_default="0"),
        sa.Column("capital_cost_total", sa.Numeric(14, 2), nullable=False, server_default="0"),
        sa.Column("storage_cost_total", sa.Numeric(14, 2), nullable=False, server_default="0"),
        sa.Column("landed_cost_total", sa.Numeric(14, 2), nullable=False, server_default="0"),
        sa.Column("unit_cost", sa.Numeric(14, 2), nullable=False, server_default="0"),
        sa.Column("created_at", sa.DateTime(), nullable=False),
        sa.CheckConstraint("received_quantity > 0 AND remaining_quantity >= 0 AND remaining_quantity <= received_quantity", name="ck_inventory_lot_quantities"),
    )
    op.create_index("ix_inventory_lots_purchase_id", "inventory_lots", ["purchase_id"])
    op.create_index("ix_inventory_lots_purchase_item_id", "inventory_lots", ["purchase_item_id"])
    op.create_index("ix_inventory_lots_receipt_id", "inventory_lots", ["receipt_id"])
    op.create_index("ix_inventory_lots_product_id", "inventory_lots", ["product_id"])
    op.create_index("ix_inventory_lots_fifo", "inventory_lots", ["product_id", "sale_ready_at", "id"])
    op.create_table(
        "inventory_lot_consumptions",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("sale_item_id", sa.Integer(), sa.ForeignKey("sale_items.id", ondelete="RESTRICT"), nullable=False),
        sa.Column("inventory_lot_id", sa.Integer(), sa.ForeignKey("inventory_lots.id", ondelete="RESTRICT"), nullable=False),
        sa.Column("quantity", sa.Integer(), nullable=False),
        sa.Column("unit_cost_snapshot", sa.Numeric(14, 2), nullable=False),
        sa.Column("created_at", sa.DateTime(), nullable=False),
        sa.CheckConstraint("quantity > 0", name="ck_inventory_consumption_quantity"),
        sa.UniqueConstraint("sale_item_id", "inventory_lot_id", name="uq_sale_item_inventory_lot"),
    )
    op.create_index("ix_inventory_lot_consumptions_sale_item_id", "inventory_lot_consumptions", ["sale_item_id"])
    op.create_index("ix_inventory_lot_consumptions_inventory_lot_id", "inventory_lot_consumptions", ["inventory_lot_id"])


def downgrade():
    op.drop_table("inventory_lot_consumptions")
    op.drop_table("inventory_lots")
    op.drop_table("stock_receipts")
    op.drop_table("stock_purchase_expenses")
    op.drop_table("stock_purchase_payments")
    op.drop_table("stock_purchase_items")
    op.drop_table("stock_purchases")
