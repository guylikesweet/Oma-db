"""Add per-user team chat read cursors."""

from alembic import op
import sqlalchemy as sa

revision = "oma20261223_chat_read_cursors"
down_revision = "oma20261222_notification_inbox"
branch_labels = None
depends_on = None


def upgrade():
    op.create_table(
        "chat_read_cursors",
        sa.Column(
            "user_id",
            sa.Integer(),
            sa.ForeignKey("users.id", ondelete="CASCADE"),
            primary_key=True,
        ),
        sa.Column(
            "last_read_message_id",
            sa.Integer(),
            sa.ForeignKey("chat_messages.id", ondelete="SET NULL"),
            nullable=True,
        ),
        sa.Column(
            "updated_at",
            sa.DateTime(),
            nullable=False,
            server_default=sa.func.now(),
        ),
    )
    op.create_index(
        "ix_chat_read_cursors_last_read_message_id",
        "chat_read_cursors",
        ["last_read_message_id"],
    )


def downgrade():
    op.drop_index(
        "ix_chat_read_cursors_last_read_message_id",
        table_name="chat_read_cursors",
    )
    op.drop_table("chat_read_cursors")
