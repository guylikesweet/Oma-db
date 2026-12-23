"""Store biometric refresh credentials per registered device."""
from alembic import op
import sqlalchemy as sa

revision = "oma20261231_biometric_devices"
down_revision = "oma20261230_catalog_validity"
branch_labels = None
depends_on = None


def upgrade():
    op.create_table(
        "device_biometric_credentials",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("user_id", sa.Integer(), sa.ForeignKey("users.id", ondelete="CASCADE"), nullable=False),
        sa.Column("device_id", sa.String(length=128), nullable=False),
        sa.Column("credential_hash", sa.String(length=255), nullable=False),
        sa.Column("created_at", sa.DateTime(), nullable=False, server_default=sa.func.now()),
        sa.Column("updated_at", sa.DateTime(), nullable=False, server_default=sa.func.now()),
        sa.Column("revoked_at", sa.DateTime(), nullable=True),
        sa.UniqueConstraint("user_id", "device_id", name="uq_device_biometric_user_device"),
    )
    op.create_index(
        "ix_device_biometric_credentials_user_id",
        "device_biometric_credentials",
        ["user_id"],
    )


def downgrade():
    op.drop_index(
        "ix_device_biometric_credentials_user_id",
        table_name="device_biometric_credentials",
    )
    op.drop_table("device_biometric_credentials")
