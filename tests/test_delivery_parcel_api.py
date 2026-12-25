import hashlib
from datetime import datetime, timedelta

import pytest

from app import create_app, db
from app.models import Delivery, DeliveryParcel, DeliveryNotification, User


class DeliveryParcelTestConfig:
    SECRET_KEY = "delivery-parcel-tests"
    SQLALCHEMY_DATABASE_URI = "sqlite:///:memory:"
    SQLALCHEMY_TRACK_MODIFICATIONS = False
    SESSION_COOKIE_SECURE = False
    TESTING = True
    PROPAGATE_EXCEPTIONS = False


@pytest.fixture()
def parcel_app():
    app = create_app(DeliveryParcelTestConfig)
    with app.app_context():
        db.create_all()
        user = User(username="parcel-handler", password_hash="test", role=User.ROLE_STAFF,
                    api_token=hashlib.sha256(b"parcel-token").hexdigest())
        db.session.add(user)
        db.session.commit()
    yield app
    with app.app_context():
        db.session.remove()
        db.drop_all()


def auth():
    return {"Authorization": "Bearer parcel-token"}


def create_run_and_two_parcels(app):
    with app.app_context():
        run = Delivery(method="Interstate transport", status=Delivery.STATUS_PENDING,
                       delivery_type="interstate_transport", route_type="interstate",
                       route_duration_minutes=50, courier_phone="08030000000")
        ready = DeliveryParcel(
            customer_name="Ada", customer_phone="08012345678",
            customer_sale_phone_snapshot="08012345678", customer_phone_confirmed=True,
            customer_phone_confirmed_at=datetime.utcnow(), delivery_address="Ikeja, Lagos",
            status=DeliveryParcel.STATUS_PENDING, package_weight_kg=1.2,
            package_dimensions="20 x 15 x 10 cm", package_length_cm=20,
            package_width_cm=15, package_height_cm=10,
            opened_photo_data=b"opened", sealed_photo_data=b"sealed", collage_photo_data=b"collage",
            expected_delivery_at=datetime.utcnow() + timedelta(hours=1),
        )
        sibling = DeliveryParcel(customer_name="Bola", customer_phone="08022222222",
                                 delivery_address="Surulere, Lagos", status=DeliveryParcel.STATUS_PENDING)
        run.parcels.extend([ready, sibling])
        db.session.add(run)
        db.session.commit()
        return run.id, ready.id, sibling.id


def test_dispatch_and_delivery_update_only_the_selected_customer_parcel(parcel_app):
    run_id, parcel_id, sibling_id = create_run_and_two_parcels(parcel_app)
    client = parcel_app.test_client()

    response = client.post(
        f"/api/v1/deliveries/{run_id}/parcels/{parcel_id}/status",
        json={"status": "Out for Delivery"}, headers=auth(),
    )
    assert response.status_code == 200
    with parcel_app.app_context():
        assert db.session.get(DeliveryParcel, parcel_id).status == DeliveryParcel.STATUS_OUT_FOR_DELIVERY
        assert db.session.get(DeliveryParcel, sibling_id).status == DeliveryParcel.STATUS_PENDING
        assert db.session.get(Delivery, run_id).status == Delivery.STATUS_PENDING

    response = client.post(
        f"/api/v1/deliveries/{run_id}/parcels/{parcel_id}/status",
        json={"status": "Delivered", "recipient_name": "Ada", "proof_reference": "OTP-123"},
        headers=auth(),
    )
    assert response.status_code == 200
    with parcel_app.app_context():
        first = db.session.get(DeliveryParcel, parcel_id)
        sibling = db.session.get(DeliveryParcel, sibling_id)
        assert first.status == DeliveryParcel.STATUS_DELIVERED
        assert first.recipient_name == "Ada"
        assert first.proof_reference == "OTP-123"
        assert sibling.status == DeliveryParcel.STATUS_PENDING
        assert db.session.get(Delivery, run_id).status == Delivery.STATUS_PENDING


def test_each_parcel_gets_its_own_notification_record(parcel_app):
    run_id, parcel_id, sibling_id = create_run_and_two_parcels(parcel_app)
    client = parcel_app.test_client()
    response = client.post(
        f"/api/v1/deliveries/{run_id}/parcels/{parcel_id}/status",
        json={"status": "Out for Delivery"}, headers=auth(),
    )
    assert response.status_code == 200

    response = client.get(f"/api/v1/delivery-parcels/{parcel_id}/notification", headers=auth())
    assert response.status_code == 200
    notice = response.get_json()
    assert notice["phone"] == "08012345678"
    assert notice["message"].splitlines()[0].startswith("Sales number:")
    assert "Courier phone: 08030000000." in notice["message"]
    assert notice["message"].splitlines()[-1] == "Please keep your phone available for the courier."
    with parcel_app.app_context():
        rows = DeliveryNotification.query.filter_by(parcel_id=parcel_id).all()
        assert len(rows) == 1
        assert rows[0].recipient_phone == "08012345678"
        assert DeliveryNotification.query.filter_by(parcel_id=sibling_id).count() == 0

    result = client.post(
        f"/api/v1/delivery-notifications/{notice['notification_id']}/result",
        json={"status": "opened"}, headers=auth(),
    )
    assert result.status_code == 200
    assert result.get_json()["status"] == "opened"



def test_dispatched_parcel_can_reconfirm_a_changed_customer_phone(parcel_app):
    run_id, parcel_id, _ = create_run_and_two_parcels(parcel_app)
    client = parcel_app.test_client()
    dispatched = client.post(
        f"/api/v1/deliveries/{run_id}/parcels/{parcel_id}/status",
        json={"status": "Out for Delivery"}, headers=auth(),
    )
    assert dispatched.status_code == 200

    response = client.post(
        f"/api/v1/delivery-parcels/{parcel_id}/contact-confirmation",
        json={"customer_contact_phone": "08099999999",
              "customer_phone_confirmed": True,
              "sale_phone_at_confirmation": ""},
        headers=auth(),
    )
    assert response.status_code == 200
    with parcel_app.app_context():
        parcel = db.session.get(DeliveryParcel, parcel_id)
        assert parcel.customer_phone == "08099999999"
        assert parcel.customer_phone_confirmed is True
        assert parcel.customer_phone_confirmed_at is not None


def test_parcel_dispatch_requires_its_own_phone_confirmation(parcel_app):
    run_id, parcel_id, sibling_id = create_run_and_two_parcels(parcel_app)
    with parcel_app.app_context():
        parcel = db.session.get(DeliveryParcel, parcel_id)
        parcel.customer_phone_confirmed = False
        db.session.commit()
    response = parcel_app.test_client().post(
        f"/api/v1/deliveries/{run_id}/parcels/{parcel_id}/status",
        json={"status": "Out for Delivery"}, headers=auth(),
    )
    assert response.status_code == 400
    assert "Confirm this customer's delivery phone" in response.get_json()["error"]
