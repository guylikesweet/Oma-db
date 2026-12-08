"""Add last-mile courier details and an append-only delivery status timeline."""
from alembic import op
import sqlalchemy as sa

revision = "oma20261208_delivery_history"
down_revision = "oma20261208_sharedspace_repair"
branch_labels = None
depends_on = None


def _add_missing(table, definitions):
    bind = op.get_bind()
    existing = {column["name"] for column in sa.inspect(bind).get_columns(table)}
    for name, column in definitions:
        if name not in existing:
            op.add_column(table, column)


def upgrade():
    _add_missing("deliveries", [
        ("courier_name", sa.Column("courier_name", sa.String(120), nullable=True)),
        ("courier_phone", sa.Column("courier_phone", sa.String(50), nullable=True)),
        ("recipient_name", sa.Column("recipient_name", sa.String(255), nullable=True)),
        ("proof_reference", sa.Column("proof_reference", sa.String(255), nullable=True)),
        ("failure_reason", sa.Column("failure_reason", sa.String(500), nullable=True)),
    ])
    if not sa.inspect(op.get_bind()).has_table("delivery_status_events"):
        op.create_table(
            "delivery_status_events",
            sa.Column("id", sa.Integer(), primary_key=True),
            sa.Column("delivery_id", sa.Integer(), sa.ForeignKey("deliveries.id", ondelete="CASCADE"), nullable=False),
            sa.Column("from_status", sa.String(50), nullable=True),
            sa.Column("to_status", sa.String(50), nullable=False),
            sa.Column("note", sa.String(500), nullable=True),
            sa.Column("changed_by_user_id", sa.Integer(), sa.ForeignKey("users.id", ondelete="SET NULL"), nullable=True),
            sa.Column("created_at", sa.DateTime(), nullable=False, server_default=sa.func.now()),
        )
    for table, name, columns in (
        ("sales", "ix_sales_batch_id", ["batch_id"]),
        ("sales", "ix_sales_delivery_id", ["delivery_id"]),
        ("deliveries", "ix_deliveries_status", ["status"]),
        ("shipment_batches", "ix_shipment_batches_status", ["status"]),
    ):
        existing = {item["name"] for item in sa.inspect(op.get_bind()).get_indexes(table)}
        if name not in existing:
            op.create_index(name, table, columns)
    op.create_index(
        "ix_delivery_status_events_delivery_id",
        "delivery_status_events",
        ["delivery_id"],
        if_not_exists=True,
    )

    # Preserve the status transitions already recorded in the existing audit
    # log so the new parcel timeline does not begin only from this release.
    if sa.inspect(op.get_bind()).has_table("audit_log"):
        op.execute("""
            INSERT INTO delivery_status_events
                (delivery_id, from_status, to_status, note, changed_by_user_id, created_at)
            SELECT target_id::INTEGER,
                   details_json::jsonb ->> 'from',
                   details_json::jsonb ->> 'to',
                   NULL,
                   user_id,
                   created_at
            FROM audit_log
            WHERE action = 'delivery.status'
              AND target_type = 'delivery'
              AND target_id ~ '^[0-9]+


def downgrade():
    # Retain operational history and proof references; a downgrade must not
    # erase records needed to investigate a delivery dispute.
    pass

              AND COALESCE(details_json, '') <> ''
        """)
        op.execute("""
            INSERT INTO delivery_status_events
                (delivery_id, from_status, to_status, note, changed_by_user_id, created_at)
            SELECT target_id::INTEGER, NULL, 'Pending', 'Delivery created',
                   user_id, created_at
            FROM audit_log
            WHERE action = 'delivery.create'
              AND target_type = 'delivery'
              AND target_id ~ '^[0-9]+


def downgrade():
    # Retain operational history and proof references; a downgrade must not
    # erase records needed to investigate a delivery dispute.
    pass

        """)


def downgrade():
    # Retain operational history and proof references; a downgrade must not
    # erase records needed to investigate a delivery dispute.
    pass
