import pytest
from app.models import ShipmentBatch
from app.services import shipment_batches


def test_new_batch_requires_a_complete_sales_manifest():
    import pytest

    with pytest.raises(
        shipment_batches.BatchValidationError,
        match="Select at least one preorder sale or stock intake",
    ):
        shipment_batches.create_batch("November Sea 01", sale_ids=[])


def test_departed_batch_rejects_individual_sale_addition():
    import pytest

    with pytest.raises(
        shipment_batches.BatchValidationError,
        match="locked when the batch is created",
    ):
        shipment_batches.add_sale_to_batch(7, 12)


def test_departed_batch_rejects_bulk_manifest_changes():
    import pytest

    with pytest.raises(
        shipment_batches.BatchValidationError,
        match="locked when the batch is created",
    ):
        shipment_batches.update_batch_sales(7, add_sale_ids=[12])

    with pytest.raises(
        shipment_batches.BatchValidationError,
        match="locked when the batch is created",
    ):
        shipment_batches.update_batch_sales(7, remove_sale_ids=[12])


def test_departed_batch_rejects_removing_an_assigned_sale():
    import pytest

    with pytest.raises(
        shipment_batches.BatchValidationError,
        match="locked when the batch is created",
    ):
        shipment_batches.remove_sale_from_batch(12)


@pytest.mark.parametrize("value", ["0", "10", "15.5", "40"])
def test_shared_space_discount_accepts_only_configured_range_endpoints_and_values(value):
    from decimal import Decimal
    assert shipment_batches.validate_shared_space_discount_percent(value) == Decimal(value)


@pytest.mark.parametrize("value", ["-0.01", "0.01", "9.99", "40.01", "100", "NaN", "Infinity", "-Infinity", "not-a-number"])
def test_shared_space_discount_rejects_values_outside_range_or_non_finite(value):
    import pytest
    with pytest.raises(shipment_batches.BatchValidationError, match="0% or between 10% and 40%"):
        shipment_batches.validate_shared_space_discount_percent(value)


def test_batch_creation_persists_shared_space_approval_snapshot_per_sale_item():
    from datetime import date
    from decimal import Decimal

    from app import create_app, db
    from app.models import Sale, SaleItem, User

    class TestConfig:
        SECRET_KEY = "shipment-approval-test-secret"
        SQLALCHEMY_DATABASE_URI = "sqlite:///:memory:"
        SQLALCHEMY_TRACK_MODIFICATIONS = False
        TESTING = True

    app = create_app(TestConfig)
    with app.app_context():
        db.create_all()
        # This isolated schema does not run Alembic migrations, so install the
        # same non-login system identity that the production migration creates.
        if User.query.filter_by(username="__annie__").first() is None:
            db.session.add(User(
                username="__annie__",
                password_hash="!system-account-disabled!",
                is_active=False,
                role=User.ROLE_STAFF,
                is_primary_admin=False,
                is_system=True,
            ))
            db.session.flush()
        # Avoid invoking the unrelated PostgreSQL-only sync sequence listener.
        db.session.info["_recording_sync_changes"] = True
        sale = Sale(
            sale_date=date(2026, 12, 1),
            customer_name="Approval snapshot customer",
            order_status="New",
            sale_type="preorder",
            subtotal_amount=Decimal("1000.00"),
            total_amount=Decimal("1000.00"),
            payment_status="Pending",
        )
        eligible = SaleItem(
            qty=1,
            product_name_snapshot="Large storage cabinet",
            shared_space_eligible=True,
            line_cbm=Decimal("0.5"),
            line_volumetric_kg=Decimal("10"),
            line_weight_kg=Decimal("12"),
        )
        no_discount = SaleItem(
            qty=1,
            product_name_snapshot="Small inserted accessory",
            shared_space_eligible=True,
            line_cbm=Decimal("0.01"),
            line_volumetric_kg=Decimal("0.2"),
            line_weight_kg=Decimal("0.3"),
        )
        sale.items.extend([eligible, no_discount])
        db.session.add(sale)
        db.session.commit()

        batch = shipment_batches.create_batch(
            "Approval snapshot batch",
            sale_ids=[sale.id],
            shared_space_discounts={
                str(eligible.id): "20",
                str(no_discount.id): "0",
            },
            shared_space_usable_space={
                str(eligible.id): "25",
                str(no_discount.id): "0",
            },
            shared_space_discount_reasons={
                str(eligible.id): "Approved after packed-space measurement.",
                str(no_discount.id): "",
            },
            commit=False,
        )
        db.session.commit()

        persisted = SaleItem.query.filter_by(id=eligible.id).one()
        persisted_no_discount = SaleItem.query.filter_by(id=no_discount.id).one()
        assert batch.id is not None
        assert persisted.shared_space_discount_percent == Decimal("20.00")
        assert persisted.shared_space_usable_space_percent == Decimal("25.00")
        assert persisted.shared_space_discount_reason == "Approved after packed-space measurement."
        assert persisted_no_discount.shared_space_discount_percent == Decimal("0.00")
        assert persisted_no_discount.shared_space_usable_space_percent is None
        assert persisted_no_discount.shared_space_discount_reason is None
