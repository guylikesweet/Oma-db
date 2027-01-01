"""Store server-generated compressed product thumbnails.

Revision ID: oma20270117_product_thumbs
Revises: oma20270116_ship_batches
Create Date: 2027-01-01
"""

from alembic import op
import sqlalchemy as sa


revision = "oma20270117_product_thumbs"
down_revision = "oma20270116_ship_batches"
branch_labels = None
depends_on = None


def upgrade():
    op.add_column(
        "products",
        sa.Column("thumbnail_data", sa.LargeBinary(), nullable=True),
    )
    op.add_column(
        "products",
        sa.Column("thumbnail_image_updated_at", sa.DateTime(), nullable=True),
    )


def downgrade():
    op.drop_column("products", "thumbnail_image_updated_at")
    op.drop_column("products", "thumbnail_data")
