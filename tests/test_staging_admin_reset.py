from werkzeug.security import check_password_hash, generate_password_hash

import pytest

from app import create_app, db
from app.models import User


class StagingAdminTestConfig:
    SECRET_KEY = "staging-admin-reset-test-secret"
    SQLALCHEMY_DATABASE_URI = "sqlite:///:memory:"
    SQLALCHEMY_TRACK_MODIFICATIONS = False
    TESTING = True
    ADMIN_USERNAME = "milestone3-admin"
    ADMIN_PASSWORD = "new-staging-only-password"


@pytest.fixture
def staging_admin_app(monkeypatch):
    monkeypatch.delenv("OMA_STAGING_RESET_ADMIN_ONCE", raising=False)
    monkeypatch.setenv("OMA_PUBLIC_BASE_URL", "https://oma-db-m2-staging-2kjz.onrender.com")
    app = create_app(StagingAdminTestConfig)
    with app.app_context():
        db.create_all()
        user = User(
            username="milestone3-admin",
            password_hash=generate_password_hash("old-staging-password"),
            api_token="old-token-digest",
            biometric_credential_hash="old-biometric-digest",
            role=User.ROLE_ADMIN,
            is_active=True,
        )
        db.session.add(user)
        db.session.commit()
    yield app
    with app.app_context():
        db.session.remove()
        db.drop_all()


def test_seed_admin_preserves_existing_staging_password_without_one_time_flag(staging_admin_app):
    result = staging_admin_app.test_cli_runner().invoke(args=["seed-admin"])
    assert result.exit_code == 0, result.output
    with staging_admin_app.app_context():
        user = User.query.filter_by(username="milestone3-admin").one()
        assert check_password_hash(user.password_hash, "old-staging-password")
        assert user.api_token == "old-token-digest"


def test_one_time_reset_updates_only_staging_admin_and_invalidates_old_credentials(staging_admin_app, monkeypatch):
    monkeypatch.setenv("OMA_STAGING_RESET_ADMIN_ONCE", "true")
    result = staging_admin_app.test_cli_runner().invoke(args=["seed-admin"])
    assert result.exit_code == 0, result.output
    with staging_admin_app.app_context():
        user = User.query.filter_by(username="milestone3-admin").one()
        assert check_password_hash(user.password_hash, "new-staging-only-password")
        assert user.api_token is None
        assert user.api_last_activity_at is None
        assert user.biometric_credential_hash is None


def test_one_time_reset_fails_closed_outside_isolated_staging(staging_admin_app, monkeypatch):
    monkeypatch.setenv("OMA_STAGING_RESET_ADMIN_ONCE", "true")
    monkeypatch.setenv("OMA_PUBLIC_BASE_URL", "https://oma-db.onrender.com")
    result = staging_admin_app.test_cli_runner().invoke(args=["seed-admin"])
    assert result.exit_code != 0
    assert "restricted to the isolated Oma migration staging service" in result.output
    with staging_admin_app.app_context():
        user = User.query.filter_by(username="milestone3-admin").one()
        assert check_password_hash(user.password_hash, "old-staging-password")
