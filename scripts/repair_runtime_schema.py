"""Repair critical production columns before the web process starts.

This is a defensive runtime guard for Oma's external PostgreSQL database.
It is intentionally idempotent. It adds required schema columns and repairs
only legacy full-payment ledger amounts that contradict the historical Paid
sale status and stored goods total. It never deletes payment or sales records.

The normal Alembic migrations remain authoritative; this guard exists because
the production database has previously reported Alembic revisions as applied
while the physical columns were missing.
"""

from __future__ import annotations

import os
import sys
from decimal import Decimal

from sqlalchemy import create_engine, text


REQUIRED_COLUMNS = {
    "products": {
        "supplier_cost": "NUMERIC(12, 2) DEFAULT 0",
        "inbound_shipping_cost": "NUMERIC(12, 2) DEFAULT 0",
        "markup_percent": "NUMERIC(8, 2) DEFAULT 0",
        "selling_price": "NUMERIC(12, 2) DEFAULT 0",
        "image_data": "BYTEA",
        "image_mimetype": "VARCHAR(50)",
        "image_filename": "VARCHAR(255)",
        "image_updated_at": "TIMESTAMP",
    },
    "users": {
        "profile_photo_data": "BYTEA",
        "profile_photo_mimetype": "VARCHAR(50)",
        "profile_photo_updated_at": "TIMESTAMP",
        "is_system": "BOOLEAN NOT NULL DEFAULT FALSE",
    },
    "app_settings": {
        "instagram_handle": "VARCHAR(100)",
        "updated_at": "TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP",
    },
    # Catalog migrations were recorded in Alembic while production's physical
    # table was missing a PDF version counter and the PDF validity snapshot.
    # Repair these additive columns before ORM catalog routes are served.
    "product_catalogs": {
        "tagline": "VARCHAR(240) NOT NULL DEFAULT 'Making trading and financing easier.'",
        "about_text": "TEXT NOT NULL DEFAULT 'Oma Group is building a connected trading ecosystem for Nigerian businesses.'",
        "contact_email": "VARCHAR(180)",
        "website": "VARCHAR(240)",
        "next_pdf_version": "INTEGER NOT NULL DEFAULT 1",
    },
    "product_catalog_pdfs": {
        "settings_updated_at": "TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP",
    },
    # Shared-space freight snapshots. These columns were added by
    # oma20261207_sharedspace_ship, but production's Alembic revision marker
    # advanced even though the physical columns were absent. The three
    # fulfilment screens all load Sale/SaleItem ORM rows, so a missing column
    # here breaks batches, order journey and deliveries together.
    "sales": {
        "shipping_cost_before_discount": "NUMERIC(12, 2)",
        "shipping_discount_amount": "NUMERIC(12, 2) NOT NULL DEFAULT 0",
    },
    "deliveries": {
        "courier_name": "VARCHAR(120)",
        "courier_phone": "VARCHAR(50)",
        "recipient_name": "VARCHAR(255)",
        "proof_reference": "VARCHAR(255)",
        "failure_reason": "VARCHAR(500)",
        # Milestone 4 delivery-preparation fields. Some production databases
        # have the migration revision recorded while these physical columns
        # are still absent; ORM reads then fail before the photo endpoint runs.
        "package_weight_kg": "NUMERIC(10, 3)",
        "package_dimensions": "VARCHAR(100)",
        "package_length_cm": "NUMERIC(10, 2)",
        "package_width_cm": "NUMERIC(10, 2)",
        "package_height_cm": "NUMERIC(10, 2)",
        "remarks": "TEXT",
        "delivery_type": "VARCHAR(40)",
        "route_type": "VARCHAR(20)",
        "logistics_company_id": "INTEGER",
        "courier_tracking_number": "VARCHAR(160)",
        "courier_estimated_charge": "NUMERIC(12, 2)",
        "courier_chargeable_weight_kg": "NUMERIC(10, 3)",
        "customer_contact_phone": "VARCHAR(50)",
        "customer_sale_phone_snapshot": "VARCHAR(50)",
        "customer_phone_confirmed": "BOOLEAN NOT NULL DEFAULT FALSE",
        "customer_phone_confirmed_at": "TIMESTAMP",
        "handler_origin": "VARCHAR(255)",
        "route_distance_km": "NUMERIC(10, 2)",
        "route_duration_minutes": "INTEGER",
        "expected_delivery_at": "TIMESTAMP",
        "opened_photo_data": "BYTEA",
        "opened_photo_mimetype": "VARCHAR(50)",
        "sealed_photo_data": "BYTEA",
        "sealed_photo_mimetype": "VARCHAR(50)",
        "collage_photo_data": "BYTEA",
        "collage_photo_mimetype": "VARCHAR(50)",
    },
    "sale_items": {
        "supplier_cost": "NUMERIC(12, 2)",
        "packing_cost": "NUMERIC(12, 2)",
        "shared_space_eligible": "BOOLEAN NOT NULL DEFAULT FALSE",
        "shared_space_discount_percent": "NUMERIC(5, 2)",
        "shared_space_usable_space_percent": "NUMERIC(5, 2)",
        "shared_space_discount_reason": "VARCHAR(500)",
        "shipping_cost_before_discount": "NUMERIC(12, 2)",
        "shipping_discount_amount": "NUMERIC(12, 2) NOT NULL DEFAULT 0",
        "actual_shipping_cost": "NUMERIC(12, 2)",
    },
    "sale_payments": {
        "voided_at": "TIMESTAMP",
        "voided_by_user_id": "INTEGER REFERENCES public.users(id) ON DELETE SET NULL",
        "void_reason": "VARCHAR(500)",
    },
    # Notification outbox columns used by current ORM/push delivery code.
    # The Alembic revision may be recorded even when a production database is
    # missing the physical claim lease column; keep the runtime guard additive.
    "notification_outbox": {
        "read_at": "TIMESTAMP",
        "claimed_at": "TIMESTAMP",
    },
    # Profit allocation ORM fields introduced after the original ledger migration.
    # Alembic can be ahead of the physical schema in older production databases.
    "profit_allocations": {
        "sale_order_id": "VARCHAR(20)",
        "sale_customer_name": "VARCHAR(255)",
        "reversed_at": "TIMESTAMP",
        "reversal_reason": "VARCHAR(40)",
        "owner_salary_dispensed_at": "TIMESTAMP",
        "business_growth_dispensed_at": "TIMESTAMP",
        "tax_emergency_dispensed_at": "TIMESTAMP",
        "owner_salary_disbursed_amount": "NUMERIC(12, 2) NOT NULL DEFAULT 0",
        "business_growth_disbursed_amount": "NUMERIC(12, 2) NOT NULL DEFAULT 0",
        "tax_emergency_disbursed_amount": "NUMERIC(12, 2) NOT NULL DEFAULT 0",
    },
    "profit_allocation_disbursements": {
        # Legacy rows are backfilled as dispensed after the one-step workflow.
        "status": "VARCHAR(24) NOT NULL DEFAULT 'dispensed'",
        "sent_to_accounts_at": "TIMESTAMP",
        "sent_to_accounts_by_user_id": "INTEGER REFERENCES public.users(id) ON DELETE SET NULL",
        "dispensed_at": "TIMESTAMP",
        "dispensed_by_user_id": "INTEGER REFERENCES public.users(id) ON DELETE SET NULL",
    },
    "chat_messages": {
        "audio_data": "BYTEA",
        "audio_mimetype": "VARCHAR(50)",
        "audio_filename": "VARCHAR(255)",
        "audio_created_at": "TIMESTAMP",
        "client_operation_id": "VARCHAR(100)",
    },
}


def database_url() -> str:
    value = os.environ.get("DATABASE_URL", "").strip()
    if not value:
        raise RuntimeError("DATABASE_URL is not configured")
    if value.startswith("postgres://"):
        value = "postgresql://" + value[len("postgres://") :]
    return value


def table_exists(connection, table: str) -> bool:
    return bool(
        connection.execute(
            text("SELECT to_regclass(:table_name) IS NOT NULL"),
            {"table_name": f"public.{table}"},
        ).scalar()
    )


def repair() -> None:
    engine = create_engine(database_url(), pool_pre_ping=True)
    repaired: list[str] = []

    with engine.connect() as connection:
        # Prevent two Render processes/deploy hooks from modifying the schema
        # concurrently. PostgreSQL releases this automatically if the process
        # dies.
        connection.execute(
            text("SELECT pg_advisory_lock(hashtext('oma-runtime-schema-repair'))")
        )

        try:
            for table, columns in REQUIRED_COLUMNS.items():
                if not table_exists(connection, table):
                    print(f"[schema-repair] table {table} is absent; skipping")
                    continue

                for column, definition in columns.items():
                    connection.execute(
                        text(
                            f'ALTER TABLE public."{table}" '
                            f'ADD COLUMN IF NOT EXISTS "{column}" {definition}'
                        )
                    )
                    repaired.append(f"{table}.{column}")

            # The PDF archive table is created here as a recovery path for
            # databases whose Alembic marker advanced without applying the DDL.
            if table_exists(connection, "product_catalogs"):
                connection.execute(text("""
                    CREATE TABLE IF NOT EXISTS public.product_catalog_pdfs (
                        id INTEGER GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
                        catalog_id INTEGER NOT NULL REFERENCES public.product_catalogs(id) ON DELETE CASCADE,
                        version INTEGER NOT NULL,
                        filename VARCHAR(255) NOT NULL,
                        pdf_data BYTEA NOT NULL,
                        file_size_bytes INTEGER NOT NULL,
                        item_count INTEGER NOT NULL,
                        valid_as_of DATE NOT NULL,
                        catalog_updated_at TIMESTAMP NOT NULL,
                        settings_updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
                        sha256 VARCHAR(64) NOT NULL,
                        generated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
                        generated_by_user_id INTEGER REFERENCES public.users(id) ON DELETE SET NULL,
                        CONSTRAINT uq_product_catalog_pdf_version UNIQUE (catalog_id, version)
                    )
                """))
                connection.execute(text("""
                    CREATE INDEX IF NOT EXISTS ix_product_catalog_pdfs_catalog_id
                    ON public.product_catalog_pdfs (catalog_id)
                """))
                connection.execute(text("""
                    CREATE INDEX IF NOT EXISTS ix_product_catalog_pdfs_generated_at
                    ON public.product_catalog_pdfs (generated_at)
                """))
                repaired.append("product_catalog_pdfs_archive")
                # Older versions of the PDF table may predate the validity snapshot.
                connection.execute(text("""
                    ALTER TABLE public.product_catalog_pdfs
                    ADD COLUMN IF NOT EXISTS settings_updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
                """))

            if table_exists(connection, "notification_outbox"):
                connection.execute(text("""
                    CREATE INDEX IF NOT EXISTS ix_notification_outbox_status_claimed
                    ON public.notification_outbox (status, claimed_at)
                """))
                connection.execute(text("""
                    CREATE INDEX IF NOT EXISTS ix_notification_outbox_user_read_id
                    ON public.notification_outbox (target_user_id, read_at, id)
                """))
                repaired.append("notification_outbox_indexes")


            # Backfill exact historical payout attribution only for buckets
            # already marked dispensed. This keeps reversal accounting intact
            # when production had the migration marker but missed these columns.
            if table_exists(connection, "profit_allocations"):
                connection.execute(text("""
                    UPDATE public.profit_allocations
                    SET owner_salary_disbursed_amount = owner_salary
                    WHERE owner_salary_dispensed_at IS NOT NULL
                      AND COALESCE(owner_salary_disbursed_amount, 0) = 0
                """))
                connection.execute(text("""
                    UPDATE public.profit_allocations
                    SET business_growth_disbursed_amount = business_growth
                    WHERE business_growth_dispensed_at IS NOT NULL
                      AND COALESCE(business_growth_disbursed_amount, 0) = 0
                """))
                connection.execute(text("""
                    UPDATE public.profit_allocations
                    SET tax_emergency_disbursed_amount = tax_emergency
                    WHERE tax_emergency_dispensed_at IS NOT NULL
                      AND COALESCE(tax_emergency_disbursed_amount, 0) = 0
                """))
                repaired.append("profit_allocation_dispensed_history")

            # Profit allocation tables are essential for monthly reconciliation.
            # A prior production migration marker advanced without creating the
            # disbursement table; repair it additively without touching ledger rows.
            if table_exists(connection, "profit_allocation_periods") and table_exists(connection, "users"):
                connection.execute(text("""
                    CREATE TABLE IF NOT EXISTS public.profit_allocation_disbursements (
                        id SERIAL PRIMARY KEY,
                        period_id INTEGER NOT NULL REFERENCES public.profit_allocation_periods(id) ON DELETE RESTRICT,
                        bucket VARCHAR(32) NOT NULL,
                        amount NUMERIC(12, 2) NOT NULL,
                        destination_account VARCHAR(160) NOT NULL,
                        transaction_reference VARCHAR(160) NOT NULL UNIQUE,
                        note VARCHAR(500),
                        disbursed_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
                        disbursed_by_user_id INTEGER REFERENCES public.users(id) ON DELETE SET NULL,
                        status VARCHAR(24) NOT NULL DEFAULT 'sent_to_accounts',
                        sent_to_accounts_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
                        sent_to_accounts_by_user_id INTEGER REFERENCES public.users(id) ON DELETE SET NULL,
                        dispensed_at TIMESTAMP,
                        dispensed_by_user_id INTEGER REFERENCES public.users(id) ON DELETE SET NULL,
                        CONSTRAINT uq_profit_disbursement_period_bucket UNIQUE (period_id, bucket),
                        CONSTRAINT ck_profit_disbursement_status CHECK (status IN ('sent_to_accounts', 'dispensed'))
                    )
                """))
                # Preserve one-step historical records as already dispensed;
                # new rows default to the first stage, sent_to_accounts.
                connection.execute(text("""
                    UPDATE public.profit_allocation_disbursements
                    SET sent_to_accounts_at = COALESCE(sent_to_accounts_at, disbursed_at),
                        sent_to_accounts_by_user_id = COALESCE(sent_to_accounts_by_user_id, disbursed_by_user_id),
                        dispensed_at = CASE
                            WHEN status = 'dispensed' THEN COALESCE(dispensed_at, disbursed_at)
                            ELSE dispensed_at
                        END,
                        dispensed_by_user_id = CASE
                            WHEN status = 'dispensed' THEN COALESCE(dispensed_by_user_id, disbursed_by_user_id)
                            ELSE dispensed_by_user_id
                        END
                """))
                connection.execute(text("""
                    ALTER TABLE public.profit_allocation_disbursements
                    ALTER COLUMN sent_to_accounts_at SET NOT NULL
                """))
                connection.execute(text("""
                    ALTER TABLE public.profit_allocation_disbursements
                    ALTER COLUMN status SET DEFAULT 'sent_to_accounts'
                """))
                connection.execute(text("""
                    DO $$
                    BEGIN
                        IF NOT EXISTS (
                            SELECT 1 FROM pg_constraint
                            WHERE conname = 'ck_profit_disbursement_status'
                              AND conrelid = 'public.profit_allocation_disbursements'::regclass
                        ) THEN
                            ALTER TABLE public.profit_allocation_disbursements
                            ADD CONSTRAINT ck_profit_disbursement_status
                            CHECK (status IN ('sent_to_accounts', 'dispensed'));
                        END IF;
                    END;
                    $$;
                """))
                connection.execute(text("""
                    CREATE INDEX IF NOT EXISTS ix_profit_allocation_disbursements_period_id
                    ON public.profit_allocation_disbursements (period_id)
                """))
                repaired.append("profit_allocation_disbursements")

                connection.execute(text("""
                    CREATE TABLE IF NOT EXISTS public.profit_allocation_adjustments (
                        id SERIAL PRIMARY KEY,
                        period_id INTEGER NOT NULL REFERENCES public.profit_allocation_periods(id) ON DELETE RESTRICT,
                        source_key VARCHAR(120) NOT NULL UNIQUE,
                        sale_order_id VARCHAR(20),
                        customer_name VARCHAR(255),
                        reason VARCHAR(40) NOT NULL,
                        eligible_profit NUMERIC(12, 2) NOT NULL DEFAULT 0,
                        owner_salary NUMERIC(12, 2) NOT NULL DEFAULT 0,
                        business_growth NUMERIC(12, 2) NOT NULL DEFAULT 0,
                        tax_emergency NUMERIC(12, 2) NOT NULL DEFAULT 0,
                        created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
                    )
                """))
                connection.execute(text("""
                    CREATE INDEX IF NOT EXISTS ix_profit_allocation_adjustments_period_id
                    ON public.profit_allocation_adjustments (period_id)
                """))
                repaired.append("profit_allocation_adjustments")

            # Keep the delivery status timeline available even if an old
            # database has an Alembic marker that is ahead of its physical schema.
            if table_exists(connection, "deliveries") and table_exists(connection, "users"):
                connection.execute(text("""
                    CREATE TABLE IF NOT EXISTS public.delivery_status_events (
                        id SERIAL PRIMARY KEY,
                        delivery_id INTEGER NOT NULL REFERENCES public.deliveries(id) ON DELETE CASCADE,
                        from_status VARCHAR(50),
                        to_status VARCHAR(50) NOT NULL,
                        note VARCHAR(500),
                        changed_by_user_id INTEGER REFERENCES public.users(id) ON DELETE SET NULL,
                        created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
                    )
                """))
                connection.execute(text("""
                    CREATE INDEX IF NOT EXISTS ix_delivery_status_events_delivery_id
                    ON public.delivery_status_events (delivery_id)
                """))
                repaired.append("delivery_status_events")

            if table_exists(connection, "sales"):
                connection.execute(text("CREATE INDEX IF NOT EXISTS ix_sales_batch_id ON public.sales (batch_id)"))
                connection.execute(text("CREATE INDEX IF NOT EXISTS ix_sales_delivery_id ON public.sales (delivery_id)"))
            if table_exists(connection, "deliveries"):
                connection.execute(text("CREATE INDEX IF NOT EXISTS ix_deliveries_status ON public.deliveries (status)"))
            if table_exists(connection, "shipment_batches"):
                connection.execute(text("CREATE INDEX IF NOT EXISTS ix_shipment_batches_status ON public.shipment_batches (status)"))

            # These two tables are required by current application code. The
            # normal Alembic migrations create them; this idempotent fallback
            # repairs databases whose revision marker advanced without the
            # physical tables. Existing sale and payment rows are preserved;
            # only verified legacy-import amounts are reconciled below.
            if table_exists(connection, "sales") and table_exists(connection, "users"):
                connection.execute(text("""
                    CREATE TABLE IF NOT EXISTS public.sale_payments (
                        id SERIAL PRIMARY KEY,
                        sale_id INTEGER NOT NULL REFERENCES public.sales(id) ON DELETE RESTRICT,
                        amount NUMERIC(12, 2) NOT NULL,
                        received_at TIMESTAMP NOT NULL,
                        transaction_reference VARCHAR(160) NOT NULL UNIQUE,
                        session_id VARCHAR(160) UNIQUE,
                        payment_method VARCHAR(40) NOT NULL DEFAULT 'bank_transfer',
                        verified_at TIMESTAMP NOT NULL,
                        verified_by_user_id INTEGER REFERENCES public.users(id),
                        created_by_user_id INTEGER REFERENCES public.users(id),
                        is_legacy BOOLEAN NOT NULL DEFAULT FALSE,
                        notes VARCHAR(500),
                        voided_at TIMESTAMP NULL,
                        voided_by_user_id INTEGER REFERENCES public.users(id) ON DELETE SET NULL,
                        void_reason VARCHAR(500) NULL
                    )
                """))
                connection.execute(text("""
                    CREATE INDEX IF NOT EXISTS ix_sale_payments_sale_id
                    ON public.sale_payments (sale_id)
                """))
                connection.execute(text("""
                    CREATE INDEX IF NOT EXISTS ix_sale_payments_received_at
                    ON public.sale_payments (received_at)
                """))
                # Inspect the historical payment states by sale kind before
                # reconciling. Wholesale/stock sales are included; this is not
                # limited to preorders.
                status_groups = connection.execute(text("""
                    SELECT COALESCE(NULLIF(BTRIM(s.sale_type), ''), '(blank)') AS sale_type,
                           COALESCE(NULLIF(BTRIM(s.payment_status), ''), '(blank)') AS payment_status,
                           COUNT(*) AS sale_count,
                           COUNT(*) FILTER (
                               WHERE NOT EXISTS (
                                   SELECT 1 FROM public.sale_payments p
                                   WHERE p.sale_id = s.id
                               )
                           ) AS without_payment_rows
                    FROM public.sales s
                    GROUP BY 1, 2
                    ORDER BY 1, 2
                """)).mappings().all()
                for group in status_groups:
                    print(
                        "[payment-history] "
                        f"sale_type={group['sale_type']} "
                        f"status={group['payment_status']} "
                        f"sales={group['sale_count']} "
                        f"without_ledger={group['without_payment_rows']}"
                    )

                # Compare the ledger against the historical sale totals.
                # This catches legacy rows that were imported with amount=0
                # because subtotal_amount was stored as zero while
                # total_amount held the actual goods value.
                ledger_groups = connection.execute(text("""
                    SELECT COALESCE(NULLIF(BTRIM(s.sale_type), ''), '(blank)') AS sale_type,
                           COALESCE(NULLIF(BTRIM(s.payment_status), ''), '(blank)') AS payment_status,
                           COUNT(DISTINCT s.id) AS sale_count,
                           COALESCE(SUM(COALESCE(NULLIF(s.subtotal_amount, 0), s.total_amount, 0)), 0) AS goods_total,
                           COALESCE(SUM(COALESCE(p.active_paid, 0)), 0) AS active_paid,
                           COALESCE(SUM(COALESCE(p.voided_paid, 0)), 0) AS voided_paid
                    FROM public.sales s
                    LEFT JOIN LATERAL (
                        SELECT SUM(amount) FILTER (WHERE voided_at IS NULL) AS active_paid,
                               SUM(amount) FILTER (WHERE voided_at IS NOT NULL) AS voided_paid
                        FROM public.sale_payments
                        WHERE sale_id = s.id
                    ) p ON TRUE
                    GROUP BY 1, 2
                    ORDER BY 1, 2
                """)).mappings().all()
                for group in ledger_groups:
                    print(
                        "[payment-ledger] "
                        f"sale_type={group['sale_type']} "
                        f"status={group['payment_status']} "
                        f"sales={group['sale_count']} "
                        f"goods_total={group['goods_total']} "
                        f"active_paid={group['active_paid']} "
                        f"voided_paid={group['voided_paid']}"
                    )

                # Recalculate only imported legacy full-payment rows. Those
                # rows are authoritative snapshots of the old Paid status,
                # not individually entered bank transfers. A legacy Paid sale
                # means the entire goods subtotal was received. Never alter
                # verified non-legacy instalments or a deliberately voided row.
                legacy_amount_fixes = connection.execute(text("""
                    SELECT p.id AS payment_id, p.sale_id,
                           p.amount AS previous_amount,
                           COALESCE(NULLIF(s.subtotal_amount, 0), s.total_amount, 0) AS corrected_amount,
                           p.transaction_reference
                    FROM public.sale_payments p
                    JOIN public.sales s ON s.id = p.sale_id
                    WHERE p.is_legacy IS TRUE
                      AND p.voided_at IS NULL
                      AND LOWER(BTRIM(COALESCE(s.payment_status, '')))
                          IN ('paid', 'fully paid', 'paid in full')
                      AND COALESCE(NULLIF(s.subtotal_amount, 0), s.total_amount, 0) > 0
                      AND p.amount IS DISTINCT FROM
                          COALESCE(NULLIF(s.subtotal_amount, 0), s.total_amount, 0)
                    FOR UPDATE OF p
                """)).mappings().all()

                corrected_legacy_total = Decimal("0")
                for fix in legacy_amount_fixes:
                    connection.execute(text("""
                        UPDATE public.sale_payments
                        SET amount = :corrected_amount,
                            notes = 'Corrected from historical fully-paid sale goods total'
                        WHERE id = :payment_id
                          AND amount = :previous_amount
                          AND is_legacy IS TRUE
                          AND voided_at IS NULL
                    """), {
                        "corrected_amount": fix["corrected_amount"],
                        "payment_id": fix["payment_id"],
                        "previous_amount": fix["previous_amount"],
                    })
                    corrected_legacy_total += Decimal(str(fix["corrected_amount"] or 0))
                    if table_exists(connection, "audit_log"):
                        connection.execute(text("""
                            INSERT INTO public.audit_log
                                (username, action, target_type, target_id,
                                 outcome, details_json, created_at)
                            VALUES (
                                'system-repair',
                                'sale.payment.legacy_amount_repaired',
                                'sale',
                                CAST(:sale_id AS VARCHAR(80)),
                                'success',
                                json_build_object(
                                    'payment_id', :payment_id,
                                    'previous_amount', CAST(:previous_amount AS TEXT),
                                    'corrected_amount', CAST(:corrected_amount AS TEXT),
                                    'transaction_reference', :reference,
                                    'source', 'legacy_paid_goods_total'
                                )::text,
                                CURRENT_TIMESTAMP
                            )
                        """), {
                            "sale_id": fix["sale_id"],
                            "payment_id": fix["payment_id"],
                            "previous_amount": str(fix["previous_amount"]),
                            "corrected_amount": str(fix["corrected_amount"]),
                            "reference": fix["transaction_reference"],
                        })

                print(
                    "[payment-reconcile] corrected "
                    f"{len(legacy_amount_fixes)} legacy payment amounts; "
                    f"goods payments total={corrected_legacy_total}"
                )

                # The previous migration matched only the exact text 'Paid'.
                # Reconcile case/whitespace variants and common full-payment
                # labels. The accepted legacy rule is that a legacy Paid sale
                # represents a fully settled goods subtotal. Never infer an
                # amount for Pending or partially-paid sales.
                # Any existing ledger row (including a voided one) blocks
                # import, so this cannot revive a voided payment or duplicate
                # an already-recorded installment.
                imported_payments = connection.execute(text("""
                    INSERT INTO public.sale_payments
                        (sale_id, amount, received_at, transaction_reference,
                         payment_method, verified_at, is_legacy, notes)
                    SELECT s.id,
                           COALESCE(NULLIF(s.subtotal_amount, 0), s.total_amount, 0),
                           COALESCE(s.created_at, CURRENT_TIMESTAMP),
                           'LEGACY-SALE-' || CAST(s.id AS VARCHAR(32)),
                           'legacy_import',
                           COALESCE(s.created_at, CURRENT_TIMESTAMP),
                           TRUE,
                           'Reconciled from historical fully-paid sale status'
                    FROM public.sales s
                    WHERE LOWER(BTRIM(COALESCE(s.payment_status, '')))
                          IN ('paid', 'fully paid', 'paid in full')
                      AND COALESCE(NULLIF(s.subtotal_amount, 0), s.total_amount, 0) > 0
                      AND NOT EXISTS (
                          SELECT 1 FROM public.sale_payments p
                          WHERE p.sale_id = s.id
                      )
                    RETURNING sale_id, amount, transaction_reference
                """)).mappings().all()

                imported_total = sum(
                    (Decimal(str(row["amount"] or 0)) for row in imported_payments),
                    Decimal("0"),
                )
                print(
                    "[payment-reconcile] imported "
                    f"{len(imported_payments)} historical fully-paid sales; "
                    f"goods payments total={imported_total}"
                )

                # Add a distinct audit event for each reconciliation so the
                # correction itself is visible without changing/deleting the
                # original audit history.
                if imported_payments and table_exists(connection, "audit_log"):
                    for row in imported_payments:
                        connection.execute(text("""
                            INSERT INTO public.audit_log
                                (username, action, target_type, target_id,
                                 outcome, details_json, created_at)
                            VALUES (
                                'system-repair',
                                'sale.payment.legacy_reconciled',
                                'sale',
                                CAST(:sale_id AS VARCHAR(80)),
                                'success',
                                json_build_object(
                                    'payment_id', :payment_id,
                                    'amount', CAST(:amount AS TEXT),
                                    'transaction_reference', :reference,
                                    'source', 'historical_paid_status'
                                )::text,
                                CURRENT_TIMESTAMP
                            )
                        """), {
                            "sale_id": row["sale_id"],
                            "payment_id": connection.execute(text("""
                                SELECT id FROM public.sale_payments
                                WHERE transaction_reference = :reference
                            """), {"reference": row["transaction_reference"]}).scalar(),
                            "amount": str(row["amount"]),
                            "reference": row["transaction_reference"],
                        })


            if table_exists(connection, "chat_messages") and table_exists(connection, "users"):
                connection.execute(text("""
                    CREATE TABLE IF NOT EXISTS public.annie_reply_tasks (
                        id SERIAL PRIMARY KEY,
                        message_id INTEGER NOT NULL UNIQUE
                            REFERENCES public.chat_messages(id) ON DELETE CASCADE,
                        asker_user_id INTEGER
                            REFERENCES public.users(id) ON DELETE SET NULL,
                        status VARCHAR(20) NOT NULL DEFAULT 'pending',
                        attempts INTEGER NOT NULL DEFAULT 0,
                        created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
                        processed_at TIMESTAMP NULL,
                        last_error TEXT NULL
                    )
                """))
                connection.execute(text("""
                    CREATE INDEX IF NOT EXISTS ix_annie_reply_tasks_status
                    ON public.annie_reply_tasks (status)
                """))
                connection.execute(text("""
                    CREATE INDEX IF NOT EXISTS ix_annie_reply_tasks_created_at
                    ON public.annie_reply_tasks (created_at)
                """))

            # The ORM selects every mapped User column even for the admin seed
            # command. Seed Annie here as well as in Alembic so this defensive
            # pre-migration repair keeps the production build self-consistent.
            if table_exists(connection, "users"):
                connection.execute(text("""
                    INSERT INTO public.users
                        (username, password_hash, created_at, is_active, role, is_primary_admin, is_system)
                    SELECT '__annie__', '!system-account-disabled!', CURRENT_TIMESTAMP,
                           FALSE, 'staff', FALSE, TRUE
                    WHERE NOT EXISTS (
                        SELECT 1 FROM public.users WHERE username = '__annie__'
                    )
                """))

            connection.commit()

            # The unique idempotency index is useful but should never prevent
            # the critical columns above from being repaired. If an old database
            # already contains conflicting non-null operation IDs, leave that
            # index to the Alembic migration and report it without rolling back
            # the successful column repair.
            if table_exists(connection, "chat_messages"):
                try:
                    connection.execute(
                        text(
                            "CREATE UNIQUE INDEX IF NOT EXISTS "
                            "ix_chat_messages_client_operation_id "
                            "ON public.chat_messages (client_operation_id)"
                        )
                    )
                    connection.commit()
                except Exception as exc:
                    connection.rollback()
                    print(
                        "[schema-repair] warning: could not create "
                        f"chat idempotency index: {exc}",
                        file=sys.stderr,
                    )

            print(
                "[schema-repair] checked/ensured "
                f"{len(repaired)} required columns"
            )
        finally:
            connection.execute(
                text(
                    "SELECT pg_advisory_unlock("
                    "hashtext('oma-runtime-schema-repair'))"
                )
            )
            connection.commit()

    engine.dispose()


if __name__ == "__main__":
    try:
        repair()
    except Exception as exc:
        print(f"[schema-repair] FAILED: {exc}", file=sys.stderr)
        raise
