"""Add reversible profit allocation snapshots and adjustment ledger."""
from alembic import op
import sqlalchemy as sa

revision = "oma20261221_profit_reversals"
down_revision = "oma20261227_del_phone"
branch_labels = None
depends_on = None


def upgrade():
    op.drop_constraint("profit_allocations_sale_id_fkey", "profit_allocations", type_="foreignkey")
    op.alter_column("profit_allocations", "sale_id", existing_type=sa.Integer(), nullable=True)
    op.create_foreign_key(
        "profit_allocations_sale_id_fkey", "profit_allocations", "sales",
        ["sale_id"], ["id"], ondelete="SET NULL",
    )
    op.add_column("profit_allocations", sa.Column("sale_order_id", sa.String(20), nullable=True))
    op.add_column("profit_allocations", sa.Column("sale_customer_name", sa.String(255), nullable=True))
    op.add_column("profit_allocations", sa.Column("reversed_at", sa.DateTime(), nullable=True))
    op.add_column("profit_allocations", sa.Column("reversal_reason", sa.String(40), nullable=True))
    op.add_column("profit_allocations", sa.Column("owner_salary_disbursed_amount", sa.Numeric(12, 2), nullable=False, server_default="0"))
    op.add_column("profit_allocations", sa.Column("business_growth_disbursed_amount", sa.Numeric(12, 2), nullable=False, server_default="0"))
    op.add_column("profit_allocations", sa.Column("tax_emergency_disbursed_amount", sa.Numeric(12, 2), nullable=False, server_default="0"))
    # Historical rows marked dispensed predate per-sale attribution. Their full
    # recorded bucket shares were included in the old aggregate transfer.
    op.execute("UPDATE profit_allocations SET owner_salary_disbursed_amount = owner_salary WHERE owner_salary_dispensed_at IS NOT NULL")
    op.execute("UPDATE profit_allocations SET business_growth_disbursed_amount = business_growth WHERE business_growth_dispensed_at IS NOT NULL")
    op.execute("UPDATE profit_allocations SET tax_emergency_disbursed_amount = tax_emergency WHERE tax_emergency_dispensed_at IS NOT NULL")
    op.create_table(
        "profit_allocation_adjustments",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("period_id", sa.Integer(), sa.ForeignKey("profit_allocation_periods.id", ondelete="RESTRICT"), nullable=False),
        sa.Column("source_key", sa.String(120), nullable=False),
        sa.Column("sale_order_id", sa.String(20), nullable=True),
        sa.Column("customer_name", sa.String(255), nullable=True),
        sa.Column("reason", sa.String(40), nullable=False),
        sa.Column("eligible_profit", sa.Numeric(12, 2), nullable=False, server_default="0"),
        sa.Column("owner_salary", sa.Numeric(12, 2), nullable=False, server_default="0"),
        sa.Column("business_growth", sa.Numeric(12, 2), nullable=False, server_default="0"),
        sa.Column("tax_emergency", sa.Numeric(12, 2), nullable=False, server_default="0"),
        sa.Column("created_at", sa.DateTime(), nullable=False, server_default=sa.func.now()),
        sa.UniqueConstraint("source_key", name="uq_profit_allocation_adjustment_source"),
    )
    op.create_index("ix_profit_allocation_adjustments_period_id", "profit_allocation_adjustments", ["period_id"])


def downgrade():
    op.drop_table("profit_allocation_adjustments")
    op.drop_column("profit_allocations", "tax_emergency_disbursed_amount")
    op.drop_column("profit_allocations", "business_growth_disbursed_amount")
    op.drop_column("profit_allocations", "owner_salary_disbursed_amount")
    op.drop_column("profit_allocations", "reversal_reason")
    op.drop_column("profit_allocations", "reversed_at")
    op.drop_column("profit_allocations", "sale_customer_name")
    op.drop_column("profit_allocations", "sale_order_id")
    op.drop_constraint("profit_allocations_sale_id_fkey", "profit_allocations", type_="foreignkey")
    op.alter_column("profit_allocations", "sale_id", existing_type=sa.Integer(), nullable=False)
    op.create_foreign_key(
        "profit_allocations_sale_id_fkey", "profit_allocations", "sales",
        ["sale_id"], ["id"], ondelete="RESTRICT",
    )
