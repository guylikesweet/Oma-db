import hashlib
from datetime import datetime, timedelta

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
        db.session.execute(
            text("""
                INSERT INTO users (username, password_hash, role, is_active, is_system)
                VALUES ('annie-system', 'unused', 'staff', TRUE, TRUE)
            """)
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



def test_fcm_token_rotation_replaces_only_the_authenticated_devices_old_token(push_app):
    client = push_app.test_client()
    headers = {"Authorization": "Bearer push-staff-token"}

    first = client.post(
        "/api/v1/notifications/register-device",
        json={"token": "old-rotating-token", "platform": "android", "notification_channel_version": "native-1"},
        headers=headers,
    )
    assert first.status_code == 200

    rotated = client.post(
        "/api/v1/notifications/register-device",
        json={
            "token": "new-rotated-token",
            "previous_token": "old-rotating-token",
            "platform": "android",
            "notification_channel_version": "native-1",
        },
        headers=headers,
    )
    assert rotated.status_code == 200

    with push_app.app_context():
        devices = PushDevice.query.all()
        assert len(devices) == 1
        assert devices[0].token == "new-rotated-token"
        assert devices[0].enabled is True
        assert devices[0].platform == "android"


def test_fcm_rotation_does_not_disable_another_users_previous_token(push_app):
    client = push_app.test_client()
    staff_headers = {"Authorization": "Bearer push-staff-token"}
    other_headers = {"Authorization": "Bearer push-other-token"}

    client.post(
        "/api/v1/notifications/register-device",
        json={"token": "other-account-token", "platform": "android"},
        headers=other_headers,
    )
    response = client.post(
        "/api/v1/notifications/register-device",
        json={
            "token": "staff-new-token",
            "previous_token": "other-account-token",
            "platform": "android",
        },
        headers=staff_headers,
    )
    assert response.status_code == 200

    with push_app.app_context():
        other_device = PushDevice.query.filter_by(token="other-account-token").one()
        staff_device = PushDevice.query.filter_by(token="staff-new-token").one()
        assert other_device.enabled is True
        assert staff_device.enabled is True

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


def _queue_staff_notification(push_app):
    staff_id = db.session.execute(text("SELECT id FROM users WHERE username='push-staff'")).scalar_one()
    push_notifications.queue_user_notification(
        staff_id, event_type="batch_arrival", title="Shipment arrived",
        body="The shipment is ready.", data={"batch_id": "17", "type": "batch_arrival"},
    )
    return staff_id


def test_outbox_retries_transient_failures_and_marks_row_failed_at_attempt_limit(push_app, monkeypatch):
    from firebase_admin import messaging

    monkeypatch.setattr(push_notifications, "_firebase", lambda: object())
    monkeypatch.setattr(messaging, "send", lambda message, app=None: (_ for _ in ()).throw(RuntimeError("temporary FCM outage")))
    with push_app.app_context():
        staff_id = _queue_staff_notification(push_app)
        db.session.add(PushDevice(user_id=staff_id, token="retry-token", platform="android", enabled=True))
        db.session.commit()

        for expected_attempt in range(1, push_notifications.MAX_ATTEMPTS + 1):
            assert push_notifications.flush_outbox() == 0
            db.session.expire_all()
            row = NotificationOutbox.query.one()
            assert row.attempts == expected_attempt
            assert row.last_error == "temporary FCM outage"
            assert row.status == ("failed" if expected_attempt == push_notifications.MAX_ATTEMPTS else "pending")


def test_outbox_marks_notification_sent_when_one_device_accepts_even_if_another_fails(push_app, monkeypatch):
    from firebase_admin import messaging

    monkeypatch.setattr(push_notifications, "_firebase", lambda: object())
    def send(message, app=None):
        if message.token == "bad-token":
            raise RuntimeError("one device rejected")
        return "accepted"
    monkeypatch.setattr(messaging, "send", send)
    with push_app.app_context():
        staff_id = _queue_staff_notification(push_app)
        db.session.add_all([
            PushDevice(user_id=staff_id, token="bad-token", platform="android", enabled=True),
            PushDevice(user_id=staff_id, token="good-token", platform="android", enabled=True),
        ])
        db.session.commit()

        assert push_notifications.flush_outbox() == 1
        row = NotificationOutbox.query.one()
        assert row.status == "sent"
        assert row.attempts == 0
        assert row.last_error == "one device rejected"


def test_outbox_disables_unregistered_device_and_keeps_row_retryable(push_app, monkeypatch):
    from firebase_admin import messaging

    monkeypatch.setattr(push_notifications, "_firebase", lambda: object())
    monkeypatch.setattr(messaging, "send", lambda message, app=None: (_ for _ in ()).throw(messaging.UnregisteredError("unregistered")))
    with push_app.app_context():
        staff_id = _queue_staff_notification(push_app)
        device = PushDevice(user_id=staff_id, token="expired-token", platform="android", enabled=True)
        db.session.add(device)
        db.session.commit()

        assert push_notifications.flush_outbox() == 0
        db.session.refresh(device)
        row = NotificationOutbox.query.one()
        assert device.enabled is False
        assert row.status == "pending"
        assert row.attempts == 1


def test_outbox_expires_old_pending_notifications_without_attempting_delivery(push_app, monkeypatch):
    monkeypatch.setattr(push_notifications, "_firebase", lambda: object())
    with push_app.app_context():
        _queue_staff_notification(push_app)
        row = NotificationOutbox.query.one()
        row.created_at = datetime.utcnow() - push_notifications.PENDING_EXPIRY - timedelta(seconds=1)
        db.session.commit()

        assert push_notifications.flush_outbox() == 0
        db.session.expire_all()
        row = NotificationOutbox.query.one()
        assert row.status == "expired"
        assert row.attempts == 0


def test_outbox_routes_only_to_enabled_devices_and_preserves_deep_link_data(push_app, monkeypatch):
    from firebase_admin import messaging

    monkeypatch.setattr(push_notifications, "_firebase", lambda: object())
    sent = []
    monkeypatch.setattr(messaging, "send", lambda message, app=None: sent.append(message) or "accepted")
    with push_app.app_context():
        staff_id = _queue_staff_notification(push_app)
        db.session.add_all([
            PushDevice(user_id=staff_id, token="enabled-token", platform="android", enabled=True, notification_channel_version="v3"),
            PushDevice(user_id=staff_id, token="disabled-token", platform="android", enabled=False, notification_channel_version="v3"),
        ])
        row = NotificationOutbox.query.one()
        row.data_json = {"type": "batch_arrival", "batch_id": "17", "transport_mode": "sea"}
        db.session.commit()

        assert push_notifications.flush_outbox() == 1
        assert [message.token for message in sent] == ["enabled-token"]
        assert sent[0].data["type"] == "batch_arrival"
        assert sent[0].data["batch_id"] == "17"
        assert sent[0].data["notification_id"] == str(row.id)
        assert sent[0].android.notification.channel_id == "oma_arrival_sea_v3"
        assert sent[0].android.notification.tag == f"oma-outbox-{row.id}"
        db.session.refresh(row)
        assert row.status == "sent"
        assert push_notifications.flush_outbox() == 0
        assert len(sent) == 1




def test_express_air_outbox_uses_the_shared_air_notification_channel(push_app, monkeypatch):
    from firebase_admin import messaging

    monkeypatch.setattr(push_notifications, "_firebase", lambda: object())
    sent = []
    monkeypatch.setattr(messaging, "send", lambda message, app=None: sent.append(message) or "accepted")

    with push_app.app_context():
        staff_id = _queue_staff_notification(push_app)
        db.session.add(PushDevice(
            user_id=staff_id, token="express-air-token", platform="android",
            enabled=True, notification_channel_version="v3",
        ))
        row = NotificationOutbox.query.one()
        row.data_json = {
            "type": "batch_arrival",
            "batch_id": "18",
            "transport_mode": "air_express",
        }
        db.session.commit()

        assert push_notifications.flush_outbox() == 1
        assert len(sent) == 1
        assert sent[0].android.notification.channel_id == "oma_arrival_air_v3"
        assert sent[0].android.notification.tag == f"oma-outbox-{row.id}"


def test_delivery_audit_update_is_enqueued_to_the_affected_staff_device(push_app):
    from app.services.annie import build_audit_update, post_annie_message

    with push_app.app_context():
        staff_id = db.session.execute(
            text("SELECT id FROM users WHERE username='push-staff'")
        ).scalar_one()
        db.session.add(PushDevice(
            user_id=staff_id, token="delivery-change-token",
            platform="android", enabled=True,
        ))
        db.session.flush()

        update = build_audit_update(
            "delivery.status",
            "delivery",
            71,
            {"from": "Out for Delivery", "to": "Returned"},
        )
        assert update["title"] == "Delivery status updated"
        message, created = post_annie_message(
            update["body"],
            event_key="delivery-status-audit-71",
            recipient_user_ids=[staff_id],
        )
        db.session.commit()

        rows = NotificationOutbox.query.filter_by(
            target_user_id=staff_id, event_type="chat_message"
        ).all()
        assert created is True
        assert "Delivery #71 changed from Out for Delivery to Returned." in message.content
        assert len(rows) == 1
        assert rows[0].title == "Annie"
        assert "Delivery #71 changed" in rows[0].data_json["message_content"]
