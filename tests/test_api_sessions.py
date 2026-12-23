"""Regression coverage for per-device API session security."""

import hashlib
from datetime import datetime, timedelta

from werkzeug.security import generate_password_hash

from app import create_app, db
from app.models import ApiSession, User


class TestConfig:
    SECRET_KEY = "api-session-test-secret"
    SQLALCHEMY_DATABASE_URI = "sqlite:///:memory:"
    SQLALCHEMY_TRACK_MODIFICATIONS = False
    TESTING = True


def _client():
    app = create_app(TestConfig)
    with app.app_context():
        db.create_all()
        user = User(
            username="session-owner",
            password_hash=generate_password_hash("correct-horse-battery"),
            role="admin",
            is_primary_admin=True,
            is_active=True,
        )
        db.session.add(user)
        db.session.commit()
    return app, app.test_client()


def _login(client, device_id, device_name):
    response = client.post(
        "/api/v1/auth/login",
        json={
            "username": "session-owner",
            "password": "correct-horse-battery",
            "device_id": device_id,
            "device_name": device_name,
        },
    )
    assert response.status_code == 200, response.get_json()
    return response.get_json()


def test_login_persists_only_a_digest_and_creates_independent_device_sessions():
    app, client = _client()
    first = _login(client, "android-primary", "Owner Android")
    second = _login(client, "android-backup", "Backup Android")

    assert first["token"] != second["token"]
    with app.app_context():
        rows = ApiSession.query.order_by(ApiSession.id.asc()).all()
        assert len(rows) == 2
        assert [row.device_id for row in rows] == [
            "android-primary",
            "android-backup",
        ]
        assert rows[0].token_hash == hashlib.sha256(
            first["token"].encode("utf-8")
        ).hexdigest()
        assert rows[1].token_hash == hashlib.sha256(
            second["token"].encode("utf-8")
        ).hexdigest()
        assert rows[0].token_hash != first["token"]
        assert rows[1].token_hash != second["token"]
        assert all(row.expires_at > datetime.utcnow() for row in rows)

    listed = client.get(
        "/api/v1/auth/sessions",
        headers={"Authorization": f"Bearer {first['token']}"},
    )
    assert listed.status_code == 200
    assert len(listed.get_json()) == 2


def test_revoking_one_device_session_does_not_revoke_another():
    app, client = _client()
    first = _login(client, "android-primary", "Owner Android")
    second = _login(client, "android-backup", "Backup Android")

    with app.app_context():
        second_session = ApiSession.query.filter_by(
            device_id="android-backup"
        ).one()
        second_session_id = second_session.id

    revoked = client.delete(
        f"/api/v1/auth/sessions/{second_session_id}",
        headers={"Authorization": f"Bearer {first['token']}"},
    )
    assert revoked.status_code == 200

    first_identity = client.get(
        "/api/v1/auth/me",
        headers={"Authorization": f"Bearer {first['token']}"},
    )
    second_identity = client.get(
        "/api/v1/auth/me",
        headers={"Authorization": f"Bearer {second['token']}"},
    )
    assert first_identity.status_code == 200
    assert second_identity.status_code == 401

    with app.app_context():
        row = db.session.get(ApiSession, second_session_id)
        assert row is not None
        assert row.revoked_at is not None


def test_inactive_session_is_revoked_at_six_hour_idle_boundary():
    app, client = _client()
    login = _login(client, "android-primary", "Owner Android")

    with app.app_context():
        row = ApiSession.query.one()
        row.last_activity_at = datetime.utcnow() - timedelta(hours=6, seconds=1)
        db.session.commit()
        session_id = row.id

    response = client.get(
        "/api/v1/auth/me",
        headers={"Authorization": f"Bearer {login['token']}"},
    )
    assert response.status_code == 401

    with app.app_context():
        row = db.session.get(ApiSession, session_id)
        assert row.revoked_at is not None



def test_session_listing_is_scoped_to_the_authenticated_user():
    app, client = _client()
    first = _login(client, "owner-device", "Owner device")

    with app.app_context():
        other = User(
            username="another-user",
            password_hash=generate_password_hash("another-correct-password"),
            role="staff",
            is_active=True,
        )
        db.session.add(other)
        db.session.commit()
        other_id = other.id

    _login_other = client.post(
        "/api/v1/auth/login",
        json={
            "username": "another-user",
            "password": "another-correct-password",
            "device_id": "staff-device",
            "device_name": "Staff device",
        },
    )
    assert _login_other.status_code == 200

    listed = client.get(
        "/api/v1/auth/sessions",
        headers={"Authorization": f"Bearer {first['token']}"},
    )
    assert listed.status_code == 200
    assert len(listed.get_json()) == 1
    assert listed.get_json()[0]["device_id"] == "owner-device"

    with app.app_context():
        assert ApiSession.query.filter_by(user_id=other_id).count() == 1


def test_logout_revokes_only_the_current_device_session():
    app, client = _client()
    first = _login(client, "android-primary", "Owner Android")
    second = _login(client, "android-backup", "Backup Android")

    response = client.post(
        "/api/v1/auth/logout",
        headers={"Authorization": f"Bearer {first['token']}"},
    )
    assert response.status_code == 200

    first_identity = client.get(
        "/api/v1/auth/me",
        headers={"Authorization": f"Bearer {first['token']}"},
    )
    second_identity = client.get(
        "/api/v1/auth/me",
        headers={"Authorization": f"Bearer {second['token']}"},
    )
    assert first_identity.status_code == 401
    assert second_identity.status_code == 200


def test_biometric_credentials_are_scoped_to_the_device_that_enrolled_them():
    app, client = _client()
    first = _login(client, "android-primary", "Owner Android")
    second = _login(client, "android-backup", "Backup Android")

    with app.app_context():
        from app.models import DeviceBiometricCredential
        rows = DeviceBiometricCredential.query.order_by(
            DeviceBiometricCredential.device_id.asc()
        ).all()
        assert len(rows) == 2
        assert {row.device_id for row in rows} == {"android-primary", "android-backup"}
        assert all(row.credential_hash not in {
            first["biometric_credential"], second["biometric_credential"]
        } for row in rows)

    accepted = client.post(
        "/api/v1/auth/biometric-login",
        json={
            "username": "session-owner",
            "credential": first["biometric_credential"],
            "device_id": "android-primary",
            "device_name": "Owner Android",
        },
    )
    assert accepted.status_code == 200

    cross_device = client.post(
        "/api/v1/auth/biometric-login",
        json={
            "username": "session-owner",
            "credential": first["biometric_credential"],
            "device_id": "android-backup",
            "device_name": "Backup Android",
        },
    )
    assert cross_device.status_code == 401


def test_biometric_login_requires_registered_device_identity():
    _, client = _client()
    enrolled = _login(client, "android-primary", "Owner Android")
    response = client.post(
        "/api/v1/auth/biometric-login",
        json={
            "username": "session-owner",
            "credential": enrolled["biometric_credential"],
        },
    )
    assert response.status_code == 400


def test_password_login_rotates_only_the_current_devices_biometric_credential():
    app, client = _client()
    first = _login(client, "android-primary", "Owner Android")
    second = _login(client, "android-backup", "Backup Android")
    refreshed = _login(client, "android-primary", "Owner Android")

    assert first["biometric_credential"] != refreshed["biometric_credential"]
    with app.app_context():
        from app.models import DeviceBiometricCredential
        rows = DeviceBiometricCredential.query.all()
        assert len(rows) == 2
        assert DeviceBiometricCredential.query.filter_by(
            device_id="android-backup"
        ).one().credential_hash
        assert DeviceBiometricCredential.query.filter_by(
            device_id="android-primary"
        ).one().credential_hash
    rejected_old = client.post(
        "/api/v1/auth/biometric-login",
        json={
            "username": "session-owner",
            "credential": first["biometric_credential"],
            "device_id": "android-primary",
        },
    )
    assert rejected_old.status_code == 401
    accepted_other = client.post(
        "/api/v1/auth/biometric-login",
        json={
            "username": "session-owner",
            "credential": second["biometric_credential"],
            "device_id": "android-backup",
        },
    )
    assert accepted_other.status_code == 200
