"""Add recoverable claim leases to Annie reply tasks."""

from alembic import op
import sqlalchemy as sa

revision = "oma20261224_annie_claims"
down_revision = "oma20261223_chat_read_cursors"
branch_labels = None
depends_on = None


def upgrade():
    op.add_column(
        "annie_reply_tasks",
        sa.Column("claimed_at", sa.DateTime(), nullable=True),
    )
    op.create_index(
        "ix_annie_reply_tasks_status_claimed",
        "annie_reply_tasks",
        ["status", "claimed_at"],
    )


def downgrade():
    op.drop_index(
        "ix_annie_reply_tasks_status_claimed",
        table_name="annie_reply_tasks",
    )
    op.drop_column("annie_reply_tasks", "claimed_at")
