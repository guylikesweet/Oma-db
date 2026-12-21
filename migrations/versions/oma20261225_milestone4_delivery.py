"""Milestone 4: logistics providers, delivery routing, parcel evidence and customer contact confirmation."""
from alembic import op
import sqlalchemy as sa

revision = "oma20261225_milestone4_delivery"
down_revision = "oma20261224_annie_claims"
branch_labels = None
depends_on = None


def _add_missing(table, definitions):
    bind = op.get_bind()
    if not sa.inspect(bind).has_table(table):
        return
    existing = {column["name"] for column in sa.inspect(bind).get_columns(table)}
    for name, column in definitions:
        if name not in existing:
            op.add_column(table, column)


def upgrade():
    bind = op.get_bind()
    inspector = sa.inspect(bind)
    if not inspector.has_table("logistics_companies"):
        op.create_table(
            "logistics_companies",
            sa.Column("id", sa.Integer(), primary_key=True),
            sa.Column("name", sa.String(160), nullable=False, unique=True),
            sa.Column("contact_phone", sa.String(50), nullable=True),
            sa.Column("website", sa.String(255), nullable=True),
            sa.Column("tracking_url_template", sa.String(500), nullable=True),
            sa.Column("is_active", sa.Boolean(), nullable=False, server_default=sa.true()),
            sa.Column("created_at", sa.DateTime(), nullable=False, server_default=sa.func.now()),
        )
    if not sa.inspect(bind).has_table("logistics_company_rates"):
        op.create_table(
            "logistics_company_rates",
            sa.Column("id", sa.Integer(), primary_key=True),
            sa.Column("company_id", sa.Integer(), sa.ForeignKey("logistics_companies.id", ondelete="CASCADE"), nullable=False),
            sa.Column("route_type", sa.String(20), nullable=False, server_default="both"),
            sa.Column("min_weight_kg", sa.Numeric(10, 3), nullable=False, server_default="0"),
            sa.Column("max_weight_kg", sa.Numeric(10, 3), nullable=True),
            sa.Column("base_fee", sa.Numeric(12, 2), nullable=False, server_default="0"),
            sa.Column("price_per_kg", sa.Numeric(12, 2), nullable=False, server_default="0"),
            sa.Column("volumetric_divisor", sa.Numeric(10, 2), nullable=False, server_default="5000"),
            sa.Column("created_at", sa.DateTime(), nullable=False, server_default=sa.func.now()),
            sa.CheckConstraint("route_type IN ('interstate', 'intra_city', 'both')", name="ck_logistics_rate_route"),
            sa.CheckConstraint("min_weight_kg >= 0", name="ck_logistics_rate_min_weight"),
            sa.CheckConstraint("max_weight_kg IS NULL OR max_weight_kg > min_weight_kg", name="ck_logistics_rate_weight_range"),
            sa.CheckConstraint("price_per_kg >= 0 AND base_fee >= 0 AND volumetric_divisor > 0", name="ck_logistics_rate_prices"),
        )
        op.create_index("ix_logistics_company_rates_company_id", "logistics_company_rates", ["company_id"])

    _add_missing("deliveries", [
        ("package_length_cm", sa.Column("package_length_cm", sa.Numeric(10, 2), nullable=True)),
        ("package_width_cm", sa.Column("package_width_cm", sa.Numeric(10, 2), nullable=True)),
        ("package_height_cm", sa.Column("package_height_cm", sa.Numeric(10, 2), nullable=True)),
        ("delivery_type", sa.Column("delivery_type", sa.String(40), nullable=True)),
        ("route_type", sa.Column("route_type", sa.String(20), nullable=True)),
        ("logistics_company_id", sa.Column("logistics_company_id", sa.Integer(), sa.ForeignKey("logistics_companies.id", ondelete="SET NULL"), nullable=True)),
        ("courier_tracking_number", sa.Column("courier_tracking_number", sa.String(160), nullable=True)),
        ("customer_contact_phone", sa.Column("customer_contact_phone", sa.String(50), nullable=True)),
        ("customer_phone_confirmed", sa.Column("customer_phone_confirmed", sa.Boolean(), nullable=False, server_default=sa.false())),
        ("customer_phone_confirmed_at", sa.Column("customer_phone_confirmed_at", sa.DateTime(), nullable=True)),
        ("handler_origin", sa.Column("handler_origin", sa.String(255), nullable=True)),
        ("route_distance_km", sa.Column("route_distance_km", sa.Numeric(10, 2), nullable=True)),
        ("route_duration_minutes", sa.Column("route_duration_minutes", sa.Integer(), nullable=True)),
        ("expected_delivery_at", sa.Column("expected_delivery_at", sa.DateTime(), nullable=True)),
        ("opened_photo_data", sa.Column("opened_photo_data", sa.LargeBinary(), nullable=True)),
        ("opened_photo_mimetype", sa.Column("opened_photo_mimetype", sa.String(50), nullable=True)),
        ("sealed_photo_data", sa.Column("sealed_photo_data", sa.LargeBinary(), nullable=True)),
        ("sealed_photo_mimetype", sa.Column("sealed_photo_mimetype", sa.String(50), nullable=True)),
        ("collage_photo_data", sa.Column("collage_photo_data", sa.LargeBinary(), nullable=True)),
        ("collage_photo_mimetype", sa.Column("collage_photo_mimetype", sa.String(50), nullable=True)),
    ])
    existing = {item["name"] for item in sa.inspect(bind).get_indexes("deliveries")}
    if "ix_deliveries_logistics_company_id" not in existing:
        op.create_index("ix_deliveries_logistics_company_id", "deliveries", ["logistics_company_id"])


def downgrade():
    # Retain delivery evidence and provider pricing history; never destroy live
    # dispatch evidence or tariff records during a rollback.
    pass
