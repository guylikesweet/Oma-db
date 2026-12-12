from decimal import Decimal
from types import SimpleNamespace

from app.services.sales import shared_space_discount_for_line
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


def test_shared_space_discount_applies_to_air_volumetric_freight():
    item = SimpleNamespace(
        shared_space_eligible=True,
        shared_space_discount_percent=Decimal("20"),
        line_cbm=Decimal("1"),
        line_volumetric_kg=Decimal("5"),
        line_weight_kg=Decimal("12"),
    )

    assert shared_space_discount_for_line(
        item, ShipmentBatch.MODE_AIR, Decimal("3000")
    ) == Decimal("3000.00")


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

def test_shared_space_discount_zero_and_full_rate_boundaries():
    eligible = SimpleNamespace(
        shared_space_eligible=True, shared_space_discount_percent=Decimal("0"),
        line_cbm=Decimal("1"), line_volumetric_kg=Decimal("5"), line_weight_kg=Decimal("12"),
    )
    assert shared_space_discount_for_line(eligible, ShipmentBatch.MODE_SEA, Decimal("600000")) == Decimal("0")

    eligible.shared_space_discount_percent = Decimal("100")
    assert shared_space_discount_for_line(eligible, ShipmentBatch.MODE_SEA, Decimal("600000")) == Decimal("600000.00")
    # Air discounts are limited to volumetric freight; packing remains excluded.
    assert shared_space_discount_for_line(eligible, ShipmentBatch.MODE_AIR, Decimal("3000")) == Decimal("15000.00")

def test_shared_space_discount_never_creates_a_negative_credit_from_invalid_negative_volume():
    item = SimpleNamespace(
        shared_space_eligible=True, shared_space_discount_percent=Decimal("100"),
        line_cbm=Decimal("-1"), line_volumetric_kg=Decimal("-5"),
    )
    assert shared_space_discount_for_line(item, ShipmentBatch.MODE_SEA, Decimal("600000")) == Decimal("0.00")
