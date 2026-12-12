import hashlib

import pytest
from sqlalchemy import text

from app import create_app, db
from app.models import NotificationOutbox, PushDevice
from app.services import push_notifications


class TestConfig:
    SECRET_KEY = "push-test-secret"
    SQLALCHEMY_DATABASE_URI = "sqlite:///:memory:"
    SQLALCHEMY_TRACK_MODIFICATIONS = False
    TESTING = True
    RATELIMIT_ENABLED = False


@pytest.fixture
def push_app(monkeypatch):
    monkeypatch.delenv("FIREBASE_CREDENTIALS_JSON", raising=False)
    monkeypatch.delenv("FIREBASE_SERVICE_ACCOUNT_JSON", raising=False)
    monkeypatch.setattr(push_notifications, "_firebase_app", None)
    monkeypatch.setattr(push_notifications, "_warned_missing_credentials", False)
    app = create_app(TestConfig)
    with app.app_context():
        db.create_all()
        for username, token in (
            ("push-staff", "push-staff-token"),
            ("push-other", "push-other-token"),
        ):
            db.session.execute(
                text("""
                    INSERT INTO users (username, password_hash, api_token, role, is_active)
                    VALUES (:username, 'unused', :token_hash, 'staff', TRUE)
                """),
                {
                    "username": username,
                    "token_hash": hashlib.sha256(token.encode()).hexdigest(),
                },
            )
        db.session.commit()
    yield app
    with app.app_context():
        db.session.remove()
        db.drop_all()


def test_register_push_device_is_authenticated_and_updates_token_owner(push_app):
    client = push_app.test_client()
    staff_headers = {"Authorization": "Bearer push-staff-token"}
    other_headers = {"Authorization": "Bearer push-other-token"}

    response = client.post(
        "/api/v1/notifications/register-device",
        json={"token": "same-fcm-token", "platform": "android", "notification_channel_version": "v3"},
        headers=staff_headers,
    )
    assert response.status_code == 200
    assert response.get_json() == {"registered": True}

    response = client.post(
        "/api/v1/notifications/register-device",
        json={"token": "same-fcm-token", "platform": "web", "notification_channel_version": "web-v1"},
        headers=other_headers,
    )
    assert response.status_code == 200

    with push_app.app_context():
        device = PushDevice.query.filter_by(token="same-fcm-token").one()
        owner = db.session.execute(text("SELECT username FROM users WHERE id=:id"), {"id": device.user_id}).scalar_one()
        assert owner == "push-other"
        assert device.platform == "web"
        assert device.notification_channel_version == "web-v1"
        assert device.enabled is True

    removed_platform = client.post(
        "/api/v1/notifications/register-device",
        json={"token": "removed-ios-token", "platform": "ios"},
        headers=staff_headers,
    )
    assert removed_platform.status_code == 400
    assert removed_platform.get_json()["error"] == "Unsupported notification platform."


def test_unregister_device_is_scoped_to_the_authenticated_owner(push_app):
    client = push_app.test_client()
    with push_app.app_context():
        staff_id = db.session.execute(text("SELECT id FROM users WHERE username='push-staff'")).scalar_one()
        db.session.add(PushDevice(user_id=staff_id, token="owned-token", platform="android", enabled=True))
        db.session.commit()

    response = client.post(
        "/api/v1/notifications/unregister-device",
        json={"token": "owned-token"},
        headers={"Authorization": "Bearer push-other-token"},
    )
    assert response.status_code == 200
    with push_app.app_context():
        device = PushDevice.query.filter_by(token="owned-token").one()
        assert device.enabled is True

    response = client.post(
        "/api/v1/notifications/unregister-device",
        json={"token": "owned-token"},
        headers={"Authorization": "Bearer push-staff-token"},
    )
    assert response.status_code == 200
    with push_app.app_context():
        device = PushDevice.query.filter_by(token="owned-token").one()
        assert device.enabled is False


def test_notification_diagnostic_never_exposes_device_tokens(push_app, monkeypatch):
    monkeypatch.setattr(push_notifications, "_firebase", lambda: None)
    client = push_app.test_client()
    with push_app.app_context():
        staff_id = db.session.execute(text("SELECT id FROM users WHERE username='push-staff'")).scalar_one()
        db.session.add(PushDevice(user_id=staff_id, token="secret-device-token", platform="android", enabled=True))
        db.session.commit()

    response = client.get(
        "/api/v1/notifications/diagnostic",
        headers={"Authorization": "Bearer push-staff-token"},
    )
    assert response.status_code == 200
    payload = response.get_json()
    assert payload["firebase_configured"] is False
    assert payload["devices"][0]["enabled"] is True
    assert "token" not in payload["devices"][0]
    assert "secret-device-token" not in response.get_data(as_text=True)


def test_outbox_keeps_notifications_pending_when_firebase_is_not_configured(push_app, monkeypatch):
    monkeypatch.setattr(push_notifications, "_firebase", lambda: None)
    with push_app.app_context():
        staff_id = db.session.execute(text("SELECT id FROM users WHERE username='push-staff'")).scalar_one()
        push_notifications.queue_user_notification(
            staff_id,
            event_type="batch_arrival",
            title="Shipment arrived",
            body="The shipment is ready for settlement.",
            data={"batch_id": "17", "type": "batch_arrival"},
        )
        db.session.commit()

        assert push_notifications.flush_outbox() == 0
        row = NotificationOutbox.query.one()
        assert row.status == "pending"
        assert row.attempts == 0
        assert row.data_json["batch_id"] == "17"
