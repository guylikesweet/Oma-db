"""Split monthly air rates into normal and express; keep legacy rates as normal."""
from alembic import op
import sqlalchemy as sa

revision = "oma20261208_air_rate_types"
down_revision = "oma20261207_sharedspace_ship"
branch_labels = None
depends_on = None


def upgrade():
    bind = op.get_bind()
    columns = {c["name"] for c in sa.inspect(bind).get_columns("monthly_air_rates")}
    if "rate_type" not in columns:
        op.add_column(
            "monthly_air_rates",
            sa.Column("rate_type", sa.String(length=16), nullable=False, server_default="normal"),
        )
    # Existing single-rate history is retained as Normal Air.
    constraints = sa.inspect(bind).get_unique_constraints("monthly_air_rates")
    for constraint in constraints:
        if constraint.get("column_names") == ["month"]:
            op.drop_constraint(constraint["name"], "monthly_air_rates", type_="unique")
    constraints = sa.inspect(bind).get_unique_constraints("monthly_air_rates")
    if not any(set(c.get("column_names") or []) == {"month", "rate_type"} for c in constraints):
        op.create_unique_constraint(
            "uq_monthly_air_rate_month_type",
            "monthly_air_rates",
            ["month", "rate_type"],
        )


def downgrade():
    op.drop_constraint("uq_monthly_air_rate_month_type", "monthly_air_rates", type_="unique")
    op.create_unique_constraint("monthly_air_rates_month_key", "monthly_air_rates", ["month"])
    op.drop_column("monthly_air_rates", "rate_type")
