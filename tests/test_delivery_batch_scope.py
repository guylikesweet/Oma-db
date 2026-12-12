from types import SimpleNamespace

import pytest

from app.services.delivery import (
    DeliveryValidationError,
    check_consolidation,
    find_consolidation_groups,
)


def sale(sale_id, batch_id, phone, name="Customer", city="Lagos", state="Lagos"):
    return SimpleNamespace(
        id=sale_id,
        batch_id=batch_id,
        customer_phone=phone,
        customer_name=name,
        customer_city=city,
        customer_state=state,
    )


def test_phone_normalization_suggests_consolidation_only_inside_same_batch():
    rows = [
        sale(1, 42, "0801 234 5678"),
        sale(2, 42, "+234 801 234 5678"),
    ]
    groups = find_consolidation_groups(rows)
    assert any(group["type"] == "phone" and group["sale_ids"] == [1, 2] for group in groups)
    assert check_consolidation(rows) == "phone"


def test_same_customer_across_different_batches_is_not_suggested_or_allowed():
    rows = [
        sale(1, 42, "0801 234 5678"),
        sale(2, 43, "+234 801 234 5678"),
    ]
    assert find_consolidation_groups(rows) == []
    with pytest.raises(DeliveryValidationError, match="same shipment batch"):
        check_consolidation(rows)


def test_unbatched_stock_sales_cannot_be_consolidated():
    rows = [
        sale(1, None, "0801 234 5678"),
        sale(2, None, "+234 801 234 5678"),
    ]
    assert find_consolidation_groups(rows) == []
    with pytest.raises(DeliveryValidationError, match="same shipment batch"):
        check_consolidation(rows)


def test_same_batch_sales_can_still_match_by_name_or_location():
    rows = [
        sale(1, 77, "0801 111 1111", name="Ada", city="Ikeja", state="Lagos"),
        sale(2, 77, "0802 222 2222", name="Ada", city="Ikeja", state="Lagos"),
    ]
    assert check_consolidation(rows) == "name"



def test_delivery_completion_requires_recipient_and_proof_at_api_boundary():
    import pytest
    from app.api import _validate_delivery_completion
    from app.models import Delivery

    with pytest.raises(ValueError, match="Recipient name is required"):
        _validate_delivery_completion(Delivery.STATUS_DELIVERED, "", "POD-123")
    with pytest.raises(ValueError, match="Proof of delivery reference is required"):
        _validate_delivery_completion(Delivery.STATUS_DELIVERED, "Ada", "")
    _validate_delivery_completion(Delivery.STATUS_DELIVERED, "Ada", "POD-123")


def test_non_delivered_status_does_not_require_delivery_proof():
    from app.api import _validate_delivery_completion
    from app.models import Delivery

    _validate_delivery_completion(Delivery.STATUS_OUT_FOR_DELIVERY, "", "")


def test_same_batch_unrelated_customers_cannot_be_forced_into_one_delivery():
    rows = [
        sale(11, 88, "0801 111 1111", name="Ada", city="Ikeja", state="Lagos"),
        sale(12, 88, "0802 222 2222", name="Bola", city="Abuja", state="FCT"),
    ]
    assert find_consolidation_groups(rows) == []
    with pytest.raises(DeliveryValidationError, match="don't share a phone number"):
        check_consolidation(rows)
