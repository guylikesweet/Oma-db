"""Add Oma catalog marketing profile and durable PDF version archive."""
from alembic import op
import sqlalchemy as sa

revision = "oma20261229_catalog_pdfs"
down_revision = "oma20261228_catalog"
branch_labels = None
depends_on = None


def upgrade():
    op.add_column("product_catalogs", sa.Column(
        "tagline", sa.String(240), nullable=False,
        server_default="Trade with confidence. Grow with Oma.",
    ))
    op.add_column("product_catalogs", sa.Column(
        "about_text", sa.Text(), nullable=False,
        server_default=(
            "OmaBuy is a Nigerian trading platform built to make trading and financing easier. "
            "We connect businesses with products and practical support, helping entrepreneurs "
            "source with clarity, manage their trade and grow with confidence."
        ),
    ))
    op.add_column("product_catalogs", sa.Column("contact_email", sa.String(180)))
    op.add_column("product_catalogs", sa.Column("website", sa.String(240)))
    op.add_column("product_catalogs", sa.Column("next_pdf_version", sa.Integer(), nullable=False, server_default="1"))
    op.create_table(
        "product_catalog_pdfs",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("catalog_id", sa.Integer(), sa.ForeignKey("product_catalogs.id", ondelete="CASCADE"), nullable=False),
        sa.Column("version", sa.Integer(), nullable=False),
        sa.Column("filename", sa.String(255), nullable=False),
        sa.Column("pdf_data", sa.LargeBinary(), nullable=False),
        sa.Column("file_size_bytes", sa.Integer(), nullable=False),
        sa.Column("item_count", sa.Integer(), nullable=False),
        sa.Column("valid_as_of", sa.Date(), nullable=False),
        sa.Column("catalog_updated_at", sa.DateTime(), nullable=False),
        sa.Column("sha256", sa.String(64), nullable=False),
        sa.Column("generated_at", sa.DateTime(), nullable=False, server_default=sa.func.now()),
        sa.Column("generated_by_user_id", sa.Integer(), sa.ForeignKey("users.id", ondelete="SET NULL")),
        sa.UniqueConstraint("catalog_id", "version", name="uq_product_catalog_pdf_version"),
    )
    op.create_index("ix_product_catalog_pdfs_catalog_id", "product_catalog_pdfs", ["catalog_id"])
    op.create_index("ix_product_catalog_pdfs_generated_at", "product_catalog_pdfs", ["generated_at"])


def downgrade():
    op.drop_index("ix_product_catalog_pdfs_generated_at", table_name="product_catalog_pdfs")
    op.drop_index("ix_product_catalog_pdfs_catalog_id", table_name="product_catalog_pdfs")
    op.drop_table("product_catalog_pdfs")
    op.drop_column("product_catalogs", "next_pdf_version")
    op.drop_column("product_catalogs", "website")
    op.drop_column("product_catalogs", "contact_email")
    op.drop_column("product_catalogs", "about_text")
    op.drop_column("product_catalogs", "tagline")
