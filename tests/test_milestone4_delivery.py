from decimal import Decimal
from types import SimpleNamespace
from io import BytesIO
from datetime import datetime

import pytest
from PIL import Image

from app.api import _validate_delivery_dispatch, _validate_return_start, _build_delivery_collage, _delivery_image, _delivery_notification_message
from app.models import Delivery


def valid_delivery(**overrides):
    values = {
        "package_weight_kg": Decimal("1.250"),
        "package_dimensions": "30 x 20 x 15 cm",
        "opened_photo_data": b"opened",
        "sealed_photo_data": b"sealed",
        "collage_photo_data": b"collage",
        "customer_contact_phone": "08012345678",
        "customer_sale_phone_snapshot": "08012345678",
        "customer_phone_confirmed": True,
        "delivery_type": "interstate_transport",
        "route_type": "interstate",
        "route_duration_minutes": 60,
        "expected_delivery_at": None,
        "logistics_company_id": None,
        "logistics_company": None,
        "courier_estimated_charge": None,
        "courier_chargeable_weight_kg": None,
        "courier_tracking_number": None,
        "sales": [SimpleNamespace(customer_phone="08012345678")],
    }
    values.update(overrides)
    return SimpleNamespace(**values)


def test_interstate_dispatch_requires_complete_parcel_evidence_and_confirmed_phone():
    _validate_delivery_dispatch(valid_delivery())


@pytest.mark.parametrize(
    ("field", "value", "message"),
    [
        ("package_weight_kg", None, "actual packed weight"),
        ("package_dimensions", "", "dimensions"),
        ("opened_photo_data", None, "photographs"),
        ("sealed_photo_data", None, "photographs"),
        ("collage_photo_data", None, "photographs"),
        ("customer_contact_phone", "", "phone number"),
        ("customer_phone_confirmed", False, "confirm"),
        ("delivery_type", None, "delivery method"),
    ],
)
def test_dispatch_rejects_incomplete_preparation(field, value, message):
    with pytest.raises(ValueError, match=message):
        _validate_delivery_dispatch(valid_delivery(**{field: value}))


def test_dispatch_rejects_stale_sale_phone_even_if_old_number_was_confirmed():
    parcel = valid_delivery(
        sales=[SimpleNamespace(customer_phone="08099998888")]
    )
    with pytest.raises(ValueError, match="contact number has changed"):
        _validate_delivery_dispatch(parcel)


def test_interstate_and_local_transport_must_match_route():
    with pytest.raises(ValueError, match="interstate destination"):
        _validate_delivery_dispatch(valid_delivery(route_type="intra_city"))
    with pytest.raises(ValueError, match="handler's city"):
        _validate_delivery_dispatch(valid_delivery(
            delivery_type="intra_city_public_transport",
            route_type="interstate",
        ))


def test_courier_dispatch_requires_company_and_tracking_number():
    with pytest.raises(ValueError, match="logistics company"):
        _validate_delivery_dispatch(valid_delivery(
            delivery_type="courier", route_type="interstate"
        ))
    with pytest.raises(ValueError, match="tracking number"):
        _validate_delivery_dispatch(valid_delivery(
            delivery_type="courier", route_type="interstate",
            logistics_company_id=4, logistics_company=SimpleNamespace(is_active=True),
            courier_tracking_number="", courier_estimated_charge=Decimal("1000"),
            courier_chargeable_weight_kg=Decimal("1.0"),
        ))
    _validate_delivery_dispatch(valid_delivery(
        delivery_type="courier", route_type="interstate",
        logistics_company_id=4, logistics_company=SimpleNamespace(is_active=True),
        courier_tracking_number="TRACK-123", courier_estimated_charge=Decimal("1000"),
        courier_chargeable_weight_kg=Decimal("1.0"),
    ))


def test_parcel_collage_contains_both_photographs_in_landscape_layout():
    opened = Image.new("RGB", (320, 240), "red")
    sealed = Image.new("RGB", (240, 320), "blue")
    result = _build_delivery_collage(opened, sealed)
    with Image.open(BytesIO(result)) as collage:
        assert collage.format == "JPEG"
        assert collage.size == (1800, 824)
        assert collage.getpixel((899, 500)) != (255, 255, 255)
        assert collage.getpixel((900, 500)) != (255, 255, 255)


def test_logistics_notification_uses_sales_number_company_method_and_tracking_only():
    delivery = SimpleNamespace(
        sales=[SimpleNamespace(customer_name="Ada", order_id="OMB-123ABC")],
        delivery_type="courier",
        method="Courier",
        logistics_company=SimpleNamespace(
            name="Fast Logistics",
            contact_phone="+234 801 234 5678",
            tracking_url_template="https://track.example/{tracking_number}",
        ),
        courier_phone="+234 809 876 5432",
        courier_tracking_number="TRACK-123",
        route_distance_km=12,
        expected_delivery_at=datetime(2026, 12, 23, 10, 0),
        route_duration_minutes=60,
    )
    message = _delivery_notification_message(delivery)
    assert "Sales number: OMB-123ABC." in message
    assert "Delivery method: Fast Logistics." in message
    assert "Tracking number: TRACK-123." in message
    assert "Courier phone:" not in message
    assert "Logistics company:" not in message
    assert "track.example" not in message
    assert "Estimated delivery: 1–5 days from now." in message
    assert "Please keep your phone available for the courier." in message
    assert "12 km" not in message


@pytest.mark.parametrize("delivery_type", ["interstate_transport", "intra_city_public_transport"])
def test_public_transport_notification_uses_courier_phone_without_tracking(delivery_type):
    delivery = SimpleNamespace(
        sales=[SimpleNamespace(customer_name="Ada", order_id="OMB-456DEF")],
        delivery_type=delivery_type,
        method="Some internal method label",
        logistics_company=None,
        courier_phone="+234 809 876 5432",
        courier_tracking_number="SHOULD-NOT-APPEAR",
        expected_delivery_at=datetime(2026, 12, 23, 10, 0),
        route_duration_minutes=60,
    )
    message = _delivery_notification_message(delivery)
    assert "Sales number: OMB-456DEF." in message
    assert "Delivery method: Public transport." in message
    assert "Courier phone: +234 809 876 5432." in message
    assert "Tracking number:" not in message
    assert "track" not in message.lower()
    assert "Estimated delivery: 23 Dec 2026, 11:00 AM." in message
    assert "Please keep your phone available for the courier."

def test_delivery_photo_upload_rejects_non_image_and_oversized_payload():
    import base64
    with pytest.raises(ValueError, match="not a readable image"):
        _delivery_image(base64.b64encode(b"not an image").decode(), "image/jpeg")
    with pytest.raises(ValueError, match="JPEG, PNG or WebP"):
        _delivery_image("", "application/pdf")


def test_return_window_allows_exactly_seven_days_and_rejects_afterwards():
    from datetime import timedelta
    delivered_at = datetime(2026, 12, 1, 12, 0)
    delivery = SimpleNamespace(status=Delivery.STATUS_DELIVERED, delivered_at=delivered_at)
    _validate_return_start(delivery, now=delivered_at + timedelta(days=7))
    with pytest.raises(ValueError, match="7-day return window has expired"):
        _validate_return_start(delivery, now=delivered_at + timedelta(days=7, seconds=1))


def test_return_cannot_start_before_delivery_is_confirmed():
    delivery = SimpleNamespace(status=Delivery.STATUS_OUT_FOR_DELIVERY, delivered_at=datetime(2026, 12, 1, 12, 0))
    with pytest.raises(ValueError, match="only begin after"):
        _validate_return_start(delivery, now=datetime(2026, 12, 2, 12, 0))
