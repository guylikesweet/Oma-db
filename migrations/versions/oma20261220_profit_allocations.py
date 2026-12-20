"""Create period profit allocation and disbursement ledgers."""
from alembic import op
import sqlalchemy as sa

revision = "oma20261220_profit_allocations"
down_revision = "oma20261220_shipping_components"
branch_labels = None
depends_on = None


def upgrade():
    op.create_table(
        "profit_allocation_periods",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("period_key", sa.String(7), nullable=False, unique=True),
        sa.Column("start_date", sa.Date(), nullable=False),
        sa.Column("end_date", sa.Date(), nullable=False),
        sa.Column("status", sa.String(24), nullable=False, server_default="outstanding"),
        sa.Column("created_at", sa.DateTime(), nullable=False, server_default=sa.func.now()),
    )
    op.create_table(
        "profit_allocations",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("period_id", sa.Integer(), sa.ForeignKey("profit_allocation_periods.id", ondelete="RESTRICT"), nullable=False, index=True),
        sa.Column("sale_id", sa.Integer(), sa.ForeignKey("sales.id", ondelete="RESTRICT"), nullable=False, unique=True),
        sa.Column("completed_at", sa.DateTime(), nullable=False),
        sa.Column("eligible_profit", sa.Numeric(12, 2), nullable=False),
        sa.Column("owner_salary", sa.Numeric(12, 2), nullable=False),
        sa.Column("business_growth", sa.Numeric(12, 2), nullable=False),
        sa.Column("tax_emergency", sa.Numeric(12, 2), nullable=False),
        sa.Column("owner_salary_dispensed_at", sa.DateTime(), nullable=True),
        sa.Column("business_growth_dispensed_at", sa.DateTime(), nullable=True),
        sa.Column("tax_emergency_dispensed_at", sa.DateTime(), nullable=True),
        sa.Column("created_at", sa.DateTime(), nullable=False, server_default=sa.func.now()),
    )
    op.create_table(
        "profit_allocation_disbursements",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("period_id", sa.Integer(), sa.ForeignKey("profit_allocation_periods.id", ondelete="RESTRICT"), nullable=False, index=True),
        sa.Column("bucket", sa.String(32), nullable=False),
        sa.Column("amount", sa.Numeric(12, 2), nullable=False),
        sa.Column("destination_account", sa.String(160), nullable=False),
        sa.Column("transaction_reference", sa.String(160), nullable=False, unique=True),
        sa.Column("note", sa.String(500), nullable=True),
        sa.Column("disbursed_at", sa.DateTime(), nullable=False, server_default=sa.func.now()),
        sa.Column("disbursed_by_user_id", sa.Integer(), sa.ForeignKey("users.id", ondelete="SET NULL"), nullable=True),
        sa.UniqueConstraint("period_id", "bucket", name="uq_profit_disbursement_period_bucket"),
    )


def downgrade():
    op.drop_table("profit_allocation_disbursements")
    op.drop_table("profit_allocations")
    op.drop_table("profit_allocation_periods")
