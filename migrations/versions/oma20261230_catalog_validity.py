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
    op.execute(
        "UPDATE product_catalogs SET tagline = 'Making trading and financing easier.' "
        "WHERE tagline = 'Trade with confidence. Grow with Oma.'"
    )
    op.execute("UPDATE product_catalogs SET updated_at = CURRENT_TIMESTAMP")
    op.execute(
        "UPDATE product_catalogs SET about_text = "
        "'Oma Group is building a connected trading ecosystem for Nigerian businesses. "
        "OmaBuy is our B2B trading platform, created to make product sourcing, trade and "
        "financing easier. We bring together clear product information and practical "
        "business support so entrepreneurs can make informed purchasing decisions and grow.' "
        "WHERE about_text = 'OmaBuy is a Nigerian trading platform built to make trading and financing easier. "
        "We connect businesses with products and practical support, helping entrepreneurs "
        "source with clarity, manage their trade and grow with confidence.'"
    )


def downgrade():
    op.drop_column("product_catalog_pdfs", "settings_updated_at")
    op.drop_column("app_settings", "updated_at")
