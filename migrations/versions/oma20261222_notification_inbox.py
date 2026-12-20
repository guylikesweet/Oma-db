"""Add a durable read state and indexes to notification inbox rows."""

from alembic import op
import sqlalchemy as sa

revision = "oma20261222_notification_inbox"
down_revision = "oma20261221_api_sessions"
branch_labels = None
depends_on = None


def upgrade():
    op.add_column(
        "notification_outbox",
        sa.Column("read_at", sa.DateTime(), nullable=True),
    )
    op.add_column(
        "notification_outbox",
        sa.Column("claimed_at", sa.DateTime(), nullable=True),
    )
    op.create_index(
        "ix_notification_outbox_status_created",
        "notification_outbox",
        ["status", "created_at"],
    )
    op.create_index(
        "ix_notification_outbox_status_claimed",
        "notification_outbox",
        ["status", "claimed_at"],
    )
    op.create_index(
        "ix_notification_outbox_user_id_id",
        "notification_outbox",
        ["target_user_id", "id"],
    )
    op.create_index(
        "ix_notification_outbox_user_read_id",
        "notification_outbox",
        ["target_user_id", "read_at", "id"],
    )


def downgrade():
    op.drop_index(
        "ix_notification_outbox_status_claimed",
        table_name="notification_outbox",
    )
    op.drop_index(
        "ix_notification_outbox_status_created",
        table_name="notification_outbox",
    )
    op.drop_index(
        "ix_notification_outbox_user_read_id",
        table_name="notification_outbox",
    )
    op.drop_index(
        "ix_notification_outbox_user_id_id",
        table_name="notification_outbox",
    )
    op.drop_column("notification_outbox", "claimed_at")
    op.drop_column("notification_outbox", "read_at")
