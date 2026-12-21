"""Remember which sale phone number was current when delivery contact was confirmed."""
from alembic import op
import sqlalchemy as sa

revision = "oma20261227_delivery_phone_snapshot"
down_revision = "oma20261226_delivery_quote"
branch_labels = None
depends_on = None


def upgrade():
    columns = {column["name"] for column in sa.inspect(op.get_bind()).get_columns("deliveries")}
    if "customer_sale_phone_snapshot" not in columns:
        op.add_column("deliveries", sa.Column("customer_sale_phone_snapshot", sa.String(50), nullable=True))


def downgrade():
    # Preserve confirmation history during rollback.
    pass
