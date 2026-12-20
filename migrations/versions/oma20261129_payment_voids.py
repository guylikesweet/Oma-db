"""Add audited void markers to verified sale payments."""
from alembic import op
import sqlalchemy as sa

revision = "oma20261129_payment_voids"
down_revision = "oma20261127_annie_tasks"
branch_labels = None
depends_on = None


def upgrade():
    bind = op.get_bind()
    columns = {c["name"] for c in sa.inspect(bind).get_columns("sale_payments")}
    if "voided_at" not in columns:
        op.add_column("sale_payments", sa.Column("voided_at", sa.DateTime(), nullable=True))
    if "voided_by_user_id" not in columns:
        op.add_column("sale_payments", sa.Column("voided_by_user_id", sa.Integer(), sa.ForeignKey("users.id", ondelete="SET NULL"), nullable=True))
    if "void_reason" not in columns:
        op.add_column("sale_payments", sa.Column("void_reason", sa.String(length=500), nullable=True))


def downgrade():
    columns = {c["name"] for c in sa.inspect(op.get_bind()).get_columns("sale_payments")}
    if "void_reason" in columns:
        op.drop_column("sale_payments", "void_reason")
    if "voided_by_user_id" in columns:
        op.drop_column("sale_payments", "voided_by_user_id")
    if "voided_at" in columns:
        op.drop_column("sale_payments", "voided_at")
