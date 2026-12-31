from decimal import Decimal
from types import SimpleNamespace

from app.services.sales import shared_space_discount_for_line, shipping_cost_components
from app.models import ShipmentBatch


def test_shared_space_discount_applies_only_to_sea_volume_freight():
    item = SimpleNamespace(
        shared_space_eligible=True,
        shared_space_discount_percent=Decimal("20"),
        line_cbm=Decimal("1.000000"),
        line_volumetric_kg=Decimal("10"),
        line_weight_kg=Decimal("12"),
    )

    # 20% of the CBM freight (₦600,000), not the separate weight-based packing fee.
    assert shared_space_discount_for_line(
        item, ShipmentBatch.MODE_SEA, Decimal("600000")
    ) == Decimal("120000.00")


def test_shared_space_discount_does_not_reduce_air_true_weight_freight():
    item = SimpleNamespace(
        shared_space_eligible=True,
        shared_space_discount_percent=Decimal("20"),
        line_cbm=Decimal("1"),
        line_volumetric_kg=Decimal("5"),
        line_weight_kg=Decimal("12"),
    )

    assert shared_space_discount_for_line(
        item, ShipmentBatch.MODE_AIR, Decimal("3000")
    ) == Decimal("0")


def test_ineligible_product_line_receives_no_shared_space_discount():
    item = SimpleNamespace(
        shared_space_eligible=False,
        shared_space_discount_percent=Decimal("20"),
        line_cbm=Decimal("1"),
        line_volumetric_kg=Decimal("5"),
    )

    assert shared_space_discount_for_line(
        item, ShipmentBatch.MODE_SEA, Decimal("600000")
    ) == Decimal("0")



def test_shipping_components_keep_volume_and_actual_weight_separate():
    volume, weight = shipping_cost_components(
        ShipmentBatch.MODE_SEA, Decimal("0.5"), Decimal("8"), Decimal("12"),
        Decimal("600000"), Decimal("1115"),
    )
    assert volume == Decimal("300000.0")
    assert weight == Decimal("13380")
    assert volume + weight == Decimal("313380.0")


def test_air_shipping_components_use_true_weight_only_without_packing():
    for mode in (ShipmentBatch.MODE_AIR, ShipmentBatch.MODE_AIR_EXPRESS):
        freight, packing = shipping_cost_components(
            mode, Decimal("0.5"), Decimal("8"), Decimal("12"),
            Decimal("3000"), Decimal("1115"),
        )
        assert freight == Decimal("36000")
        assert packing == Decimal("0")


def test_shipment_batch_selects_separate_normal_and_express_air_rates(monkeypatch):
    from datetime import date
    from app.services import rates

    def rate_lookup(_date, rate_type="normal"):
        return Decimal("5000") if rate_type == "express" else Decimal("3000")

    monkeypatch.setattr(rates, "require_air_rate_for_month", rate_lookup)
    assert rates.get_volume_rate(ShipmentBatch.MODE_AIR, date(2026, 12, 31)) == Decimal("3000")
    assert rates.get_volume_rate(ShipmentBatch.MODE_AIR_EXPRESS, date(2026, 12, 31)) == Decimal("5000")


def test_shared_space_discount_validator_accepts_zero_as_no_discount():
    from app.services.shipment_batches import validate_shared_space_discount_percent

    assert validate_shared_space_discount_percent("0") == Decimal("0")


def test_shared_space_discount_validator_accepts_approved_range():
    from app.services.shipment_batches import validate_shared_space_discount_percent

    assert validate_shared_space_discount_percent("10") == Decimal("10")
    assert validate_shared_space_discount_percent("40") == Decimal("40")


def test_shared_space_discount_validator_rejects_unapproved_values():
    import pytest
    from app.services.shipment_batches import BatchValidationError, validate_shared_space_discount_percent

    for value in ("-1", "1", "9.99", "40.01", "NaN", "Infinity", "not-a-number"):
        with pytest.raises(BatchValidationError):
            validate_shared_space_discount_percent(value)


def test_shared_space_usable_space_percentage_requires_finite_zero_to_100():
    import pytest
    from app.services.shipment_batches import (
        BatchValidationError,
        validate_shared_space_usable_space_percent,
    )

    assert validate_shared_space_usable_space_percent("20") == Decimal("20")
    assert validate_shared_space_usable_space_percent("100") == Decimal("100")
    for value in ("-0.01", "100.01", "NaN", "Infinity", "not-a-number"):
        with pytest.raises(BatchValidationError):
            validate_shared_space_usable_space_percent(value)


def test_shared_space_discount_requires_at_least_20_percent_usable_space_and_reason():
    from app.services.shipment_batches import (
        BatchValidationError,
        validate_shared_space_discount_percent,
        validate_shared_space_usable_space_percent,
    )

    discount = validate_shared_space_discount_percent("20")
    usable = validate_shared_space_usable_space_percent("20")
    reason = "Approved after packed interior measurement."
    assert discount == Decimal("20")
    assert usable >= Decimal("20")
    assert len(reason) >= 10

    import pytest
    assert validate_shared_space_discount_percent("0") == Decimal("0")
    with pytest.raises(BatchValidationError):
        from app.services.shipment_batches import validate_shared_space_approval
        validate_shared_space_approval("10", "19.99", "Approval reason is present.")


def test_shared_space_approval_requires_usable_space_and_reason_only_for_positive_discount():
    import pytest
    from app.services.shipment_batches import (
        BatchValidationError,
        validate_shared_space_approval,
    )

    assert validate_shared_space_approval("0", "0", "") == (Decimal("0"), None, None)
    assert validate_shared_space_approval(
        "10", "20", "Measured packed usable space approved."
    ) == (Decimal("10"), Decimal("20"), "Measured packed usable space approved.")
    with pytest.raises(BatchValidationError, match="at least 20%"):
        validate_shared_space_approval("10", "19.99", "Approval reason is present.")
    with pytest.raises(BatchValidationError, match="at least 10 characters"):
        validate_shared_space_approval("10", "20", "short")
    with pytest.raises(BatchValidationError, match="500 characters"):
        validate_shared_space_approval("10", "20", "x" * 501)


def test_shared_space_approval_summary_explains_discount_reason_to_customer():
    from app.services.notifications import _shared_space_approval_summary

    sale = SimpleNamespace(items=[
        SimpleNamespace(
            shipping_discount_amount=Decimal("250"),
            product_name_snapshot="Storage cabinet",
            product=SimpleNamespace(name="Storage cabinet"),
            shared_space_usable_space_percent=Decimal("25.00"),
            shared_space_discount_reason="Approved after handler measured packed interior clearance.",
        ),
        SimpleNamespace(
            shipping_discount_amount=Decimal("0"),
            product_name_snapshot="Other item",
            product=SimpleNamespace(name="Other item"),
            shared_space_usable_space_percent=None,
            shared_space_discount_reason=None,
        ),
    ])
    summary = _shared_space_approval_summary(sale)
    assert "Storage cabinet" in summary
    assert "25%" in summary
    assert "Approved after handler measured packed interior clearance." in summary
    assert "Other item" not in summary
