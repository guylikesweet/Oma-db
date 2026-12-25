from types import SimpleNamespace

import pytest

from app.api import _group_sales_into_delivery_parcels, _validate_individual_parcel_dispatch
from app.models import DeliveryParcel


def sale(sale_id, batch_id, phone, name, address):
    return SimpleNamespace(
        id=sale_id, batch_id=batch_id, customer_phone=phone,
        customer_name=name, customer_address=address,
        sale_type="stock" if batch_id is None else "preorder",
    )


def ready_parcel(phone="08012345678"):
    customer_sale = sale(1, 12, phone, "Ada", "12 Ikeja Road")
    return SimpleNamespace(
        package_weight_kg=1.25, package_dimensions="20 x 15 x 10 cm",
        opened_photo_data=b"opened", sealed_photo_data=b"sealed", collage_photo_data=b"collage",
        customer_phone_confirmed=True, customer_phone=phone,
        customer_sale_phone_snapshot=phone, sales=[customer_sale],
        expected_delivery_at=None,
    )


def test_mixed_stock_and_preorder_orders_for_same_phone_form_one_customer_parcel():
    rows = [
        sale(1, 12, "0801 234 5678", "Ada", "12 Ikeja Road"),
        sale(2, None, "+234 801 234 5678", "Ada", "12 Ikeja Road"),
    ]
    groups = _group_sales_into_delivery_parcels(rows)
    assert len(groups) == 1
    assert [x.id for x in groups[0]] == [1, 2]


def test_different_customer_numbers_form_separate_parcels_in_one_run():
    rows = [
        sale(1, 12, "0801 111 1111", "Ada", "12 Ikeja Road"),
        sale(2, 13, "0802 222 2222", "Bola", "14 Ikeja Road"),
    ]
    groups = _group_sales_into_delivery_parcels(rows)
    assert len(groups) == 2
    assert {group[0].customer_name for group in groups} == {"Ada", "Bola"}


def test_sales_without_any_customer_identity_never_get_merged():
    rows = [
        sale(1, 12, "", "", ""),
        sale(2, None, None, "", ""),
    ]
    groups = _group_sales_into_delivery_parcels(rows)
    assert len(groups) == 2


def test_missing_phone_falls_back_to_normalized_name_and_address():
    rows = [
        sale(1, 12, "", " Ada ", "12 IKEJA ROAD "),
        sale(2, None, None, "ada", "12 ikeja road"),
    ]
    groups = _group_sales_into_delivery_parcels(rows)
    assert len(groups) == 1
    assert [x.id for x in groups[0]] == [1, 2]


def test_parcel_dispatch_requires_individual_weight_photos_phone_and_eta():
    parcel = ready_parcel()
    run = SimpleNamespace(delivery_type="interstate_transport", route_duration_minutes=45)
    _validate_individual_parcel_dispatch(parcel, run)
    parcel.customer_phone_confirmed = False
    with pytest.raises(ValueError, match="Confirm this customer's delivery phone"):
        _validate_individual_parcel_dispatch(parcel, run)


def test_parcel_dispatch_rejects_changed_sale_phone_even_if_other_parcel_is_ready():
    parcel = ready_parcel()
    parcel.sales[0].customer_phone = "08099999999"
    run = SimpleNamespace(delivery_type="interstate_transport", route_duration_minutes=45)
    with pytest.raises(ValueError, match="sale phone changed"):
        _validate_individual_parcel_dispatch(parcel, run)


def test_parcel_dispatch_requires_opened_and_sealed_photos_for_that_parcel():
    parcel = ready_parcel()
    parcel.sealed_photo_data = None
    run = SimpleNamespace(delivery_type="interstate_transport", route_duration_minutes=45)
    with pytest.raises(ValueError, match="opened and sealed photographs"):
        _validate_individual_parcel_dispatch(parcel, run)
