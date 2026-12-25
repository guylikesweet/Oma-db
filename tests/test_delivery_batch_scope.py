from types import SimpleNamespace

import pytest

from app.services.delivery import (
    DeliveryValidationError,
    check_consolidation,
    find_consolidation_groups,
)


def sale(sale_id, batch_id, phone, name="Customer", city="Lagos", state="Lagos", sale_type="preorder"):
    return SimpleNamespace(
        id=sale_id,
        batch_id=batch_id,
        sale_type=sale_type,
        customer_phone=phone,
        customer_name=name,
        customer_city=city,
        customer_state=state,
    )


def test_phone_normalization_suggests_cross_batch_and_stock_preorder_group():
    rows = [
        sale(1, 42, "0801 234 5678", sale_type="preorder"),
        sale(2, None, "+234 801 234 5678", sale_type="stock"),
    ]
    groups = find_consolidation_groups(rows)
    assert any(group["type"] == "phone" and group["sale_ids"] == [1, 2] for group in groups)
    assert check_consolidation(rows) == "phone"


def test_same_customer_across_different_batches_is_suggested_and_allowed():
    rows = [
        sale(1, 42, "0801 234 5678"),
        sale(2, 43, "+234 801 234 5678"),
    ]
    groups = find_consolidation_groups(rows)
    assert any(group["type"] == "phone" and group["sale_ids"] == [1, 2] for group in groups)
    assert check_consolidation(rows) == "phone"


def test_unbatched_stock_sales_can_be_consolidated():
    rows = [
        sale(1, None, "0801 234 5678", sale_type="stock"),
        sale(2, None, "+234 801 234 5678", sale_type="stock"),
    ]
    assert any(group["type"] == "phone" for group in find_consolidation_groups(rows))
    assert check_consolidation(rows) == "phone"


def test_city_match_can_combine_preorder_and_stock_across_batches():
    rows = [
        sale(1, 77, "0801 111 1111", name="Ada", city="Ikeja", state="Lagos", sale_type="preorder"),
        sale(2, None, "0802 222 2222", name="Bola", city="Ikeja", state="Lagos", sale_type="stock"),
    ]
    assert check_consolidation(rows) == "city"
    assert any(group["type"] == "city" and group["sale_ids"] == [1, 2] for group in find_consolidation_groups(rows))


def test_state_match_is_available_when_city_differs():
    rows = [
        sale(1, 77, "0801 111 1111", name="Ada", city="Ikeja", state="Lagos"),
        sale(2, 88, "0802 222 2222", name="Bola", city="Surulere", state="Lagos"),
    ]
    assert check_consolidation(rows) == "state"
    assert any(group["type"] == "state" and group["sale_ids"] == [1, 2] for group in find_consolidation_groups(rows))


def test_same_name_matches_across_batches():
    rows = [
        sale(1, 77, "0801 111 1111", name="Ada", city="Ikeja", state="Lagos"),
        sale(2, 88, "0802 222 2222", name=" ada ", city="Abuja", state="FCT"),
    ]
    assert check_consolidation(rows) == "name"


def test_unrelated_customers_cannot_be_forced_into_one_delivery():
    rows = [
        sale(11, 88, "0801 111 1111", name="Ada", city="Ikeja", state="Lagos"),
        sale(12, None, "0802 222 2222", name="Bola", city="Abuja", state="FCT", sale_type="stock"),
    ]
    assert find_consolidation_groups(rows) == []
    with pytest.raises(DeliveryValidationError, match="don't share a phone number"):
        check_consolidation(rows)


def test_delivery_completion_requires_recipient_and_proof_at_api_boundary():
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
