"""Read-only acceptance smoke for the isolated Milestone 2 staging database.

This script runs after migrations and admin seeding. It deliberately performs
no business writes: it checks the live PostgreSQL schema, Alembic state, and
the dedicated staging administrator before Gunicorn starts.
"""

from __future__ import annotations

import os

from sqlalchemy import create_engine, inspect, text

from repair_runtime_schema import REQUIRED_COLUMNS, database_url


def main() -> None:
    username = os.environ.get("ADMIN_USERNAME", "").strip()
    if not username:
        raise RuntimeError("ADMIN_USERNAME is not configured")

    engine = create_engine(database_url(), pool_pre_ping=True)
    try:
        with engine.connect() as connection:
            inspector = inspect(connection)
            tables = set(inspector.get_table_names(schema="public"))
            required_tables = set(REQUIRED_COLUMNS) | {
                "alembic_version",
                "shipment_batches",
                "delivery_status_events",
            }
            missing_tables = sorted(required_tables - tables)
            if missing_tables:
                raise RuntimeError(
                    "Staging database is missing required tables: "
                    + ", ".join(missing_tables)
                )

            missing_columns: list[str] = []
            checked_columns = 0
            for table_name, columns in REQUIRED_COLUMNS.items():
                existing = {
                    column["name"]
                    for column in inspector.get_columns(table_name, schema="public")
                }
                checked_columns += len(columns)
                missing_columns.extend(
                    f"{table_name}.{column_name}"
                    for column_name in columns
                    if column_name not in existing
                )
            if missing_columns:
                raise RuntimeError(
                    "Staging database is missing required columns: "
                    + ", ".join(sorted(missing_columns))
                )

            heads = connection.execute(
                text("SELECT version_num FROM public.alembic_version")
            ).scalars().all()
            if len(heads) != 1:
                raise RuntimeError(
                    f"Expected one Alembic head in staging, found {len(heads)}"
                )

            admin = connection.execute(
                text(
                    "SELECT role, is_active FROM public.users "
                    "WHERE username = :username"
                ),
                {"username": username},
            ).first()
            if admin is None or str(admin[0]).strip().lower() != "admin" or not bool(admin[1]):
                raise RuntimeError(
                    "The configured staging administrator is missing or inactive"
                )

            counts = {}
            for table_name in (
                "sales",
                "sale_payments",
                "shipment_batches",
                "deliveries",
                "chat_messages",
            ):
                counts[table_name] = connection.execute(
                    text(f'SELECT COUNT(*) FROM public."{table_name}"')
                ).scalar_one()

            print(
                "STAGING_SCHEMA_SMOKE_OK "
                f"alembic_head={heads[0]} "
                f"required_tables={len(required_tables)} "
                f"required_columns={checked_columns} "
                "staging_admin=active "
                f"record_counts={counts}"
            )

        # Exercise the actual Flask entrypoint and authenticated API on the
        # isolated staging service whenever the Next.js client is enabled.
        if os.environ.get("OMA_NEXT_WEB_ENABLED", "").strip().lower() in {"1", "true", "yes"}:
            from app import create_app

            flask_app = create_app()
            with flask_app.test_client() as client:
                web_response = client.get("/webapp/")
                if web_response.status_code != 200:
                    raise RuntimeError(
                        f"Next.js web entrypoint returned HTTP {web_response.status_code}"
                    )
                web_html = web_response.get_data(as_text=True)
                if "OmaSales" not in web_html or "/webapp/_next/" not in web_html:
                    raise RuntimeError(
                        "Next.js entrypoint is missing its title or static asset base path"
                    )

                login_response = client.post(
                    "/api/v1/auth/login",
                    json={
                        "username": username,
                        "password": os.environ.get("ADMIN_PASSWORD", ""),
                    },
                )
                login_payload = login_response.get_json(silent=True) or {}
                token = login_payload.get("token")
                if login_response.status_code != 200 or not token:
                    raise RuntimeError(
                        "Staging web smoke could not authenticate the configured administrator"
                    )

                headers = {"Authorization": f"Bearer {token}"}
                me_response = client.get("/api/v1/auth/me", headers=headers)
                dashboard_response = client.get("/api/v1/dashboard", headers=headers)
                if me_response.status_code != 200 or dashboard_response.status_code != 200:
                    raise RuntimeError(
                        "Staging web smoke failed authenticated profile or dashboard API checks"
                    )
                me_payload = me_response.get_json(silent=True) or {}
                if me_payload.get("username") != username:
                    raise RuntimeError("Staging web smoke authenticated the wrong user")

                print(
                    "STAGING_WEB_SMOKE_OK "
                    "web_entrypoint=200 login=200 profile=200 dashboard=200"
                )
    finally:
        engine.dispose()


if __name__ == "__main__":
    main()
