"Add sale-only custom preorder items with immutable product snapshots."
from alembic import op
import sqlalchemy as sa

revision = "oma20270103_custom_preorder_items"
down_revision = "oma20270102_delivery_parcels"
branch_labels = None
depends_on = None


def upgrade():
    with op.batch_alter_table("sale_items") as batch:
        batch.alter_column("product_id", existing_type=sa.Integer(), nullable=True)
        batch.add_column(sa.Column("product_name_snapshot", sa.String(255), nullable=True))
        batch.add_column(sa.Column("product_description_snapshot", sa.Text(), nullable=True))
        batch.add_column(sa.Column("length_cm_snapshot", sa.Numeric(10, 2), nullable=True))
        batch.add_column(sa.Column("width_cm_snapshot", sa.Numeric(10, 2), nullable=True))
        batch.add_column(sa.Column("height_cm_snapshot", sa.Numeric(10, 2), nullable=True))
        batch.add_column(sa.Column("actual_weight_kg_snapshot", sa.Numeric(10, 3), nullable=True))
    op.execute(sa.text("UPDATE sale_items SET product_name_snapshot = (SELECT name FROM products WHERE products.id = sale_items.product_id) WHERE product_name_snapshot IS NULL"))


def downgrade():
    bind = op.get_bind()
    count = bind.execute(sa.text("SELECT COUNT(*) FROM sale_items WHERE product_id IS NULL")).scalar()
    if count:
        raise RuntimeError("Cannot downgrade while custom preorder sale items exist.")
    with op.batch_alter_table("sale_items") as batch:
        batch.drop_column("actual_weight_kg_snapshot")
        batch.drop_column("height_cm_snapshot")
        batch.drop_column("width_cm_snapshot")
        batch.drop_column("length_cm_snapshot")
        batch.drop_column("product_description_snapshot")
        batch.drop_column("product_name_snapshot")
        batch.alter_column("product_id", existing_type=sa.Integer(), nullable=False)
