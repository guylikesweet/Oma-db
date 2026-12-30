"""Separate profit transfers from final dispensation confirmation."""
from alembic import op
import sqlalchemy as sa

revision = "oma20270109_profit_stages"
down_revision = "oma20270108_stock_events"
branch_labels = None
depends_on = None


def upgrade():
    op.add_column(
        "profit_allocation_disbursements",
        sa.Column("status", sa.String(length=24), nullable=False, server_default="dispensed"),
    )
    op.add_column(
        "profit_allocation_disbursements",
        sa.Column("sent_to_accounts_at", sa.DateTime(), nullable=True),
    )
    op.add_column(
        "profit_allocation_disbursements",
        sa.Column("sent_to_accounts_by_user_id", sa.Integer(), sa.ForeignKey("users.id", ondelete="SET NULL")),
    )
    op.add_column(
        "profit_allocation_disbursements",
        sa.Column("dispensed_at", sa.DateTime(), nullable=True),
    )
    op.add_column(
        "profit_allocation_disbursements",
        sa.Column("dispensed_by_user_id", sa.Integer(), sa.ForeignKey("users.id", ondelete="SET NULL")),
    )
    # Existing one-step records are historical completed transfers.
    op.execute("""
        UPDATE profit_allocation_disbursements
        SET sent_to_accounts_at = disbursed_at,
            sent_to_accounts_by_user_id = disbursed_by_user_id,
            dispensed_at = disbursed_at,
            dispensed_by_user_id = disbursed_by_user_id,
            status = 'dispensed'
    """)
    op.alter_column(
        "profit_allocation_disbursements", "sent_to_accounts_at",
        existing_type=sa.DateTime(), nullable=False,
    )
    op.create_check_constraint(
        "ck_profit_disbursement_status",
        "profit_allocation_disbursements",
        "status IN ('sent_to_accounts', 'dispensed')",
    )
    op.alter_column(
        "profit_allocation_disbursements", "status",
        existing_type=sa.String(length=24),
        server_default="sent_to_accounts",
    )


def downgrade():
    op.drop_constraint("ck_profit_disbursement_status", "profit_allocation_disbursements", type_="check")
    op.drop_column("profit_allocation_disbursements", "dispensed_by_user_id")
    op.drop_column("profit_allocation_disbursements", "dispensed_at")
    op.drop_column("profit_allocation_disbursements", "sent_to_accounts_by_user_id")
    op.drop_column("profit_allocation_disbursements", "sent_to_accounts_at")
    op.drop_column("profit_allocation_disbursements", "status")
