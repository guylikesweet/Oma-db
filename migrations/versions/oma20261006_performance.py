"""Stage 7 performance indexes for dashboard and operational queries.

These indexes target columns used repeatedly by dashboard counts, sales/report
filters, shipment status lookups, and mobile idempotency diagnostics. The
migration is intentionally idempotent because production runtime schema
repair may have already created some of these indexes.
"""

from alembic import op
from sqlalchemy import inspect


revision = "oma20261006_performance"
down_revision = "oma20261006_push_channels"
branch_labels = None
depends_on = None


INDEXES = (
    ("ix_sales_sale_date", "sales", ["sale_date"]),
    ("ix_sales_order_status", "sales", ["order_status"]),
    ("ix_sales_batch_id", "sales", ["batch_id"]),
    ("ix_sales_delivery_id", "sales", ["delivery_id"]),
    ("ix_sales_shipping_payment_settled", "sales", ["shipping_payment_settled"]),
    ("ix_products_stock", "products", ["stock"]),
    ("ix_shipment_batches_status", "shipment_batches", ["status"]),
    ("ix_deliveries_status", "deliveries", ["status"]),
    ("ix_shipping_shipping_status", "shipping", ["shipping_status"]),
    ("ix_mobile_operations_status", "mobile_operations", ["status"]),
)


def upgrade():
    bind = op.get_bind()
    inspector = inspect(bind)
    for name, table, columns in INDEXES:
        if not inspector.has_table(table):
            continue
        existing = {item["name"] for item in inspector.get_indexes(table)}
        if name not in existing:
            op.create_index(name, table, columns)
            inspector = inspect(bind)


def downgrade():
    bind = op.get_bind()
    inspector = inspect(bind)
    for name, table, _columns in reversed(INDEXES):
        if inspector.has_table(table):
            existing = {item["name"] for item in inspector.get_indexes(table)}
            if name in existing:
                op.drop_index(name, table_name=table)
                inspector = inspect(bind)
