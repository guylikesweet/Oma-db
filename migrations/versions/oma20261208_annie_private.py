"""Create the primary-admin-only Annie private assistant conversation."""
from alembic import op
import sqlalchemy as sa

revision = "oma20261208_annie_private"
down_revision = "oma20261208_air_batch_mode"
branch_labels = None
depends_on = None


def upgrade():
    op.create_table(
        "annie_private_messages",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("primary_admin_id", sa.Integer(), sa.ForeignKey("users.id", ondelete="CASCADE"), nullable=False),
        sa.Column("sender_role", sa.String(length=12), nullable=False),
        sa.Column("content", sa.Text(), nullable=False),
        sa.Column("is_team_draft", sa.Boolean(), nullable=False, server_default=sa.false()),
        sa.Column("team_message_id", sa.Integer(), sa.ForeignKey("chat_messages.id", ondelete="SET NULL"), nullable=True),
        sa.Column("created_at", sa.DateTime(), nullable=False, server_default=sa.func.now()),
    )
    op.create_index("ix_annie_private_messages_primary_admin_id", "annie_private_messages", ["primary_admin_id"])


def downgrade():
    op.drop_index("ix_annie_private_messages_primary_admin_id", table_name="annie_private_messages")
    op.drop_table("annie_private_messages")
