"""Read-only deployment gate for the isolated Oma staging database.

Run after Alembic upgrades and seed-admin, before Gunicorn starts. It verifies
that the physical database schema matches the SQLAlchemy model metadata and
that the applied Alembic revision set matches the repository's migration heads.
It never inserts, updates, or deletes business data.
"""

from __future__ import annotations

from pathlib import Path

from alembic.config import Config
from alembic.script import ScriptDirectory
from sqlalchemy import inspect, text

from app import create_app, db


def expected_migration_heads() -> set[str]:
    migration_dir = Path(__file__).resolve().parents[1] / "migrations"
    config = Config()
    config.set_main_option("script_location", str(migration_dir))
    return set(ScriptDirectory.from_config(config).get_heads())


def schema_drift(engine, metadata, expected_heads: set[str] | None = None) -> dict:
    inspector = inspect(engine)
    existing_tables = set(inspector.get_table_names())
    required_tables = set(metadata.tables)
    missing_tables = sorted(required_tables - existing_tables)
    missing_columns: dict[str, list[str]] = {}

    for table_name in sorted(required_tables & existing_tables):
        actual_columns = {column["name"] for column in inspector.get_columns(table_name)}
        expected_columns = set(metadata.tables[table_name].columns.keys())
        missing = sorted(expected_columns - actual_columns)
        if missing:
            missing_columns[table_name] = missing

    applied_heads: list[str] = []
    migration_error = None
    if expected_heads is not None:
        if "alembic_version" not in existing_tables:
            migration_error = "alembic_version table is missing"
        else:
            with engine.connect() as connection:
                applied_heads = sorted(
                    row[0]
                    for row in connection.execute(
                        text("SELECT version_num FROM alembic_version")
                    ).fetchall()
                )
            if set(applied_heads) != expected_heads:
                migration_error = (
                    f"database revisions {applied_heads} do not match "
                    f"repository heads {sorted(expected_heads)}"
                )

    return {
        "missing_tables": missing_tables,
        "missing_columns": missing_columns,
        "applied_heads": applied_heads,
        "migration_error": migration_error,
    }


def validate_database(engine, metadata, expected_heads: set[str] | None = None) -> dict:
    report = schema_drift(engine, metadata, expected_heads)
    if report["missing_tables"] or report["missing_columns"] or report["migration_error"]:
        raise RuntimeError(f"Staging schema validation failed: {report}")
    return report


def main() -> None:
    # Suppress the app-factory's production-only runtime repair: this command
    # is a verification gate after migrations, not a schema-mutating step.
    import os
    os.environ["FLASK_RUN_FROM_CLI"] = "true"
    app = create_app()
    with app.app_context():
        report = validate_database(db.engine, db.metadata, expected_migration_heads())
        print(
            "[staging-schema-smoke] PASS "
            f"tables={len(db.metadata.tables)} "
            f"applied_heads={','.join(report['applied_heads'])}"
        )


if __name__ == "__main__":
    main()
