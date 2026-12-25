"""Add independently tracked parcels to shared delivery runs."""
from alembic import op
import sqlalchemy as sa

revision = "oma20270102_delivery_parcels"
down_revision = "oma20261231_biometric_devices"
branch_labels = None
depends_on = None


def upgrade():
    op.create_table(
        "delivery_parcels",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("delivery_id", sa.Integer(), sa.ForeignKey("deliveries.id", ondelete="CASCADE"), nullable=False),
        sa.Column("customer_name", sa.String(255)),
        sa.Column("customer_phone", sa.String(50)),
        sa.Column("customer_sale_phone_snapshot", sa.String(50)),
        sa.Column("customer_phone_confirmed", sa.Boolean(), nullable=False, server_default=sa.false()),
        sa.Column("customer_phone_confirmed_at", sa.DateTime()),
        sa.Column("delivery_address", sa.Text()),
        sa.Column("status", sa.String(50), nullable=False, server_default="Pending"),
        sa.Column("package_weight_kg", sa.Numeric(10, 3)),
        sa.Column("package_dimensions", sa.String(100)),
        sa.Column("package_length_cm", sa.Numeric(10, 2)),
        sa.Column("package_width_cm", sa.Numeric(10, 2)),
        sa.Column("package_height_cm", sa.Numeric(10, 2)),
        sa.Column("remarks", sa.Text()),
        sa.Column("opened_photo_data", sa.LargeBinary()),
        sa.Column("opened_photo_mimetype", sa.String(50)),
        sa.Column("sealed_photo_data", sa.LargeBinary()),
        sa.Column("sealed_photo_mimetype", sa.String(50)),
        sa.Column("collage_photo_data", sa.LargeBinary()),
        sa.Column("collage_photo_mimetype", sa.String(50)),
        sa.Column("recipient_name", sa.String(255)),
        sa.Column("proof_reference", sa.String(255)),
        sa.Column("failure_reason", sa.String(500)),
        sa.Column("courier_tracking_number", sa.String(160)),
        sa.Column("courier_estimated_charge", sa.Numeric(12, 2)),
        sa.Column("courier_chargeable_weight_kg", sa.Numeric(10, 3)),
        sa.Column("expected_delivery_at", sa.DateTime()),
        sa.Column("shipped_at", sa.DateTime()),
        sa.Column("delivered_at", sa.DateTime()),
        sa.Column("returned_at", sa.DateTime()),
        sa.Column("created_at", sa.DateTime(), nullable=False, server_default=sa.func.now()),
    )
    op.create_index("ix_delivery_parcels_delivery_id", "delivery_parcels", ["delivery_id"])
    op.create_table(
        "delivery_parcel_sales",
        sa.Column("parcel_id", sa.Integer(), sa.ForeignKey("delivery_parcels.id", ondelete="CASCADE"), primary_key=True),
        sa.Column("sale_id", sa.Integer(), sa.ForeignKey("sales.id", ondelete="CASCADE"), nullable=False, unique=True),
    )
    op.create_table(
        "delivery_notifications",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("parcel_id", sa.Integer(), sa.ForeignKey("delivery_parcels.id", ondelete="CASCADE"), nullable=False),
        sa.Column("channel", sa.String(30), nullable=False, server_default="whatsapp"),
        sa.Column("recipient_phone", sa.String(50), nullable=False),
        sa.Column("message", sa.Text(), nullable=False),
        sa.Column("status", sa.String(30), nullable=False, server_default="prepared"),
        sa.Column("error", sa.String(500)),
        sa.Column("attempt_number", sa.Integer(), nullable=False, server_default="1"),
        sa.Column("created_at", sa.DateTime(), nullable=False, server_default=sa.func.now()),
        sa.Column("created_by_user_id", sa.Integer(), sa.ForeignKey("users.id", ondelete="SET NULL")),
    )
    op.create_index("ix_delivery_notifications_parcel_id", "delivery_notifications", ["parcel_id"])
    op.create_table(
        "delivery_parcel_status_events",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("parcel_id", sa.Integer(), sa.ForeignKey("delivery_parcels.id", ondelete="CASCADE"), nullable=False),
        sa.Column("from_status", sa.String(50)),
        sa.Column("to_status", sa.String(50), nullable=False),
        sa.Column("note", sa.String(500)),
        sa.Column("changed_by_user_id", sa.Integer(), sa.ForeignKey("users.id", ondelete="SET NULL")),
        sa.Column("created_at", sa.DateTime(), nullable=False, server_default=sa.func.now()),
    )
    op.create_index("ix_delivery_parcel_status_events_parcel_id", "delivery_parcel_status_events", ["parcel_id"])

    # Preserve existing runs and sale links. A historical consolidated run is
    # split by normalized customer phone; if absent, by name + address. Shared
    # legacy photos are retained on the run and are NOT copied to multiple
    # customers, because that would falsely imply parcel-specific evidence.
    bind = op.get_bind()
    deliveries = bind.execute(sa.text("SELECT id, customer_contact_phone, customer_sale_phone_snapshot, customer_phone_confirmed, customer_phone_confirmed_at, delivery_address, package_weight_kg, package_dimensions, package_length_cm, package_width_cm, package_height_cm, remarks, opened_photo_data, opened_photo_mimetype, sealed_photo_data, sealed_photo_mimetype, collage_photo_data, collage_photo_mimetype, recipient_name, proof_reference, failure_reason, shipped_at, delivered_at, returned_at, status FROM deliveries")).mappings().all()
    for d in deliveries:
        sales = bind.execute(sa.text("SELECT id, customer_name, customer_phone, customer_address FROM sales WHERE delivery_id=:id ORDER BY id"), {"id": d["id"]}).mappings().all()
        groups = {}
        for sale in sales:
            raw_phone = "".join(ch for ch in str(sale["customer_phone"] or "") if ch.isdigit())
            phone = raw_phone[-10:] if len(raw_phone) >= 10 else ""
            name = str(sale["customer_name"] or "").strip().lower()
            address = str(sale["customer_address"] or "").strip().lower()
            key = ("phone", phone) if phone else ("identity", (name, address)) if (name and address) else ("sale", sale["id"])
            groups.setdefault(key, []).append(sale)
        if not groups:
            groups[("legacy", d["id"])] = []
        for group in groups.values():
            single = len(groups) == 1
            result = bind.execute(sa.text("""INSERT INTO delivery_parcels
                (delivery_id, customer_name, customer_phone, customer_sale_phone_snapshot, customer_phone_confirmed, customer_phone_confirmed_at, delivery_address, status, package_weight_kg, package_dimensions, package_length_cm, package_width_cm, package_height_cm, remarks, opened_photo_data, opened_photo_mimetype, sealed_photo_data, sealed_photo_mimetype, collage_photo_data, collage_photo_mimetype, recipient_name, proof_reference, failure_reason, shipped_at, delivered_at, returned_at)
                VALUES (:delivery_id, :customer_name, :customer_phone, :snapshot, :confirmed, :confirmed_at, :address, :status, :weight, :dimensions, :length, :width, :height, :remarks, :opened, :opened_type, :sealed, :sealed_type, :collage, :collage_type, :recipient, :proof, :failure, :shipped, :delivered, :returned) RETURNING id"""), {
                "delivery_id": d["id"], "customer_name": group[0]["customer_name"] if group else "Customer",
                "customer_phone": (d["customer_contact_phone"] if single else group[0]["customer_phone"]) if group else d["customer_contact_phone"],
                "snapshot": (d["customer_sale_phone_snapshot"] if single else group[0]["customer_phone"]) if group else d["customer_sale_phone_snapshot"],
                "confirmed": bool(d["customer_phone_confirmed"]) if single else False,
                "confirmed_at": d["customer_phone_confirmed_at"] if single else None,
                "address": (group[0]["customer_address"] if group else d["delivery_address"]),
                "status": d["status"] or "Pending", "weight": d["package_weight_kg"] if single else None,
                "dimensions": d["package_dimensions"] if single else None, "length": d["package_length_cm"] if single else None,
                "width": d["package_width_cm"] if single else None, "height": d["package_height_cm"] if single else None,
                "remarks": d["remarks"] if single else None,
                "opened": d["opened_photo_data"] if single else None, "opened_type": d["opened_photo_mimetype"] if single else None,
                "sealed": d["sealed_photo_data"] if single else None, "sealed_type": d["sealed_photo_mimetype"] if single else None,
                "collage": d["collage_photo_data"] if single else None, "collage_type": d["collage_photo_mimetype"] if single else None,
                "recipient": d["recipient_name"] if single else None, "proof": d["proof_reference"] if single else None,
                "failure": d["failure_reason"] if single else None, "shipped": d["shipped_at"],
                "delivered": d["delivered_at"], "returned": d["returned_at"],
            }).scalar_one()
            bind.execute(sa.text("INSERT INTO delivery_parcel_status_events (parcel_id, from_status, to_status, note, created_at) VALUES (:parcel, NULL, :status, :note, CURRENT_TIMESTAMP)"), {"parcel": result, "status": d["status"] or "Pending", "note": "Migrated from delivery run; prior history remains on the run."})
            for sale in group:
                bind.execute(sa.text("INSERT INTO delivery_parcel_sales (parcel_id, sale_id) VALUES (:parcel, :sale)"), {"parcel": result, "sale": sale["id"]})


def downgrade():
    op.drop_index("ix_delivery_parcel_status_events_parcel_id", table_name="delivery_parcel_status_events")
    op.drop_table("delivery_parcel_status_events")
    op.drop_index("ix_delivery_notifications_parcel_id", table_name="delivery_notifications")
    op.drop_table("delivery_notifications")
    op.drop_table("delivery_parcel_sales")
    op.drop_index("ix_delivery_parcels_delivery_id", table_name="delivery_parcels")
    op.drop_table("delivery_parcels")
