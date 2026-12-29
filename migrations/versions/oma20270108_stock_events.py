"""Add stock purchase event history and estimated expense records."""
from alembic import op
import sqlalchemy as sa

revision = "oma20270108_stock_events"
down_revision = "oma20270107_lot_adjustments"
branch_labels = None
depends_on = None


def upgrade():
    op.alter_column("stock_purchase_expenses", "paid_at",
                    existing_type=sa.DateTime(), nullable=True)
    op.add_column("stock_purchase_expenses", sa.Column(
        "is_estimate", sa.Boolean(), nullable=False, server_default=sa.false()))
    op.add_column("stock_purchase_expenses", sa.Column(
        "actualizes_expense_id", sa.Integer(),
        sa.ForeignKey("stock_purchase_expenses.id", ondelete="SET NULL")))
    op.create_table(
        "stock_purchase_events",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("purchase_id", sa.Integer(), sa.ForeignKey("stock_purchases.id", ondelete="CASCADE"), nullable=False),
        sa.Column("event_type", sa.String(40), nullable=False),
        sa.Column("event_at", sa.DateTime(), nullable=False),
        sa.Column("details", sa.String(1000)),
        sa.Column("actor_user_id", sa.Integer(), sa.ForeignKey("users.id", ondelete="SET NULL")),
        sa.Column("created_at", sa.DateTime(), nullable=False),
    )
    op.create_index("ix_stock_purchase_events_purchase_id", "stock_purchase_events", ["purchase_id"])
    op.create_index("ix_stock_purchase_events_event_type", "stock_purchase_events", ["event_type"])


def downgrade():
    op.drop_table("stock_purchase_events")
    op.drop_column("stock_purchase_expenses", "actualizes_expense_id")
    op.drop_column("stock_purchase_expenses", "is_estimate")
    op.alter_column("stock_purchase_expenses", "paid_at",
                    existing_type=sa.DateTime(), nullable=False)
