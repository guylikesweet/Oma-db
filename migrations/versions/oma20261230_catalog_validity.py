"""Track business settings in catalog PDF validity snapshots."""
from alembic import op
import sqlalchemy as sa

revision = "oma20261230_catalog_validity"
down_revision = "oma20261229_catalog_pdfs"
branch_labels = None
depends_on = None


def upgrade():
    op.add_column(
        "app_settings",
        sa.Column("updated_at", sa.DateTime(), nullable=False, server_default=sa.func.now()),
    )
    op.add_column(
        "product_catalog_pdfs",
        sa.Column("settings_updated_at", sa.DateTime(), nullable=False, server_default=sa.func.now()),
    )


def downgrade():
    op.drop_column("product_catalog_pdfs", "settings_updated_at")
    op.drop_column("app_settings", "updated_at")
