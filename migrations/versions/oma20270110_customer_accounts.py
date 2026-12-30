"""Add customer profiles and independent deposit/credit ledger."""
from alembic import op
import sqlalchemy as sa

revision = "oma20270110_customer_accounts"
down_revision = "oma20270109_profit_stages"
branch_labels = None
depends_on = None


def upgrade():
    op.create_table(
        "customer_accounts",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("name", sa.String(length=255), nullable=False),
        sa.Column("normalized_name", sa.String(length=255), nullable=False),
        sa.Column("phone", sa.String(length=50), nullable=True),
        sa.Column("address", sa.Text(), nullable=True),
        sa.Column("city", sa.String(length=100), nullable=True),
        sa.Column("state", sa.String(length=100), nullable=True),
        sa.Column("created_at", sa.DateTime(), nullable=False, server_default=sa.func.now()),
        sa.Column("updated_at", sa.DateTime(), nullable=False, server_default=sa.func.now()),
        sa.UniqueConstraint("normalized_name", name="uq_customer_accounts_normalized_name"),
    )
    op.create_index("ix_customer_accounts_normalized_name", "customer_accounts", ["normalized_name"])
    op.create_table(
        "customer_ledger_entries",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("customer_id", sa.Integer(), sa.ForeignKey("customer_accounts.id", ondelete="RESTRICT"), nullable=False),
        sa.Column("entry_type", sa.String(length=24), nullable=False),
        sa.Column("amount", sa.Numeric(12, 2), nullable=False),
        sa.Column("reference", sa.String(length=160), nullable=False),
        sa.Column("payment_method", sa.String(length=40), nullable=True),
        sa.Column("notes", sa.String(length=500), nullable=True),
        sa.Column("created_at", sa.DateTime(), nullable=False, server_default=sa.func.now()),
        sa.Column("created_by_user_id", sa.Integer(), sa.ForeignKey("users.id"), nullable=True),
        sa.Column("voided_at", sa.DateTime(), nullable=True),
        sa.Column("voided_by_user_id", sa.Integer(), sa.ForeignKey("users.id", ondelete="SET NULL"), nullable=True),
        sa.Column("void_reason", sa.String(length=500), nullable=True),
        sa.UniqueConstraint("reference", name="uq_customer_ledger_entries_reference"),
        sa.CheckConstraint("entry_type IN ('deposit', 'credit')", name="ck_customer_ledger_entry_type"),
        sa.CheckConstraint("amount > 0", name="ck_customer_ledger_entry_positive_amount"),
    )
    op.create_index("ix_customer_ledger_entries_customer_id", "customer_ledger_entries", ["customer_id"])
    op.add_column("sales", sa.Column("customer_id", sa.Integer(), nullable=True))
    op.create_foreign_key(
        "fk_sales_customer_id_customer_accounts", "sales", "customer_accounts",
        ["customer_id"], ["id"], ondelete="SET NULL",
    )
    op.create_index("ix_sales_customer_id", "sales", ["customer_id"])
    # Backfill accounts from historical sales so existing customers can use
    # the independent ledger immediately after deployment.
    op.execute("""
        INSERT INTO customer_accounts
            (name, normalized_name, phone, address, city, state, created_at, updated_at)
        SELECT DISTINCT ON (lower(regexp_replace(trim(customer_name), '\\s+', ' ', 'g')))
            trim(customer_name),
            lower(regexp_replace(trim(customer_name), '\\s+', ' ', 'g')),
            NULLIF(trim(customer_phone), ''),
            NULLIF(trim(customer_address), ''),
            NULLIF(trim(customer_city), ''),
            NULLIF(trim(customer_state), ''),
            CURRENT_TIMESTAMP,
            CURRENT_TIMESTAMP
        FROM sales
        WHERE NULLIF(trim(customer_name), '') IS NOT NULL
        ORDER BY lower(regexp_replace(trim(customer_name), '\\s+', ' ', 'g')), id DESC
    """)
    op.execute("""
        UPDATE sales AS s
        SET customer_id = c.id
        FROM customer_accounts AS c
        WHERE lower(regexp_replace(trim(s.customer_name), '\\s+', ' ', 'g')) = c.normalized_name
    """)


def downgrade():
    op.drop_index("ix_sales_customer_id", table_name="sales")
    op.drop_constraint("fk_sales_customer_id_customer_accounts", "sales", type_="foreignkey")
    op.drop_column("sales", "customer_id")
    op.drop_index("ix_customer_ledger_entries_customer_id", table_name="customer_ledger_entries")
    op.drop_table("customer_ledger_entries")
    op.drop_index("ix_customer_accounts_normalized_name", table_name="customer_accounts")
    op.drop_table("customer_accounts")
