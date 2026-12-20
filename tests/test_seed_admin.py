from werkzeug.security import check_password_hash, generate_password_hash

from app import create_app, db
from app.models import User


class SeedAdminTestConfig:
    SECRET_KEY = "seed-admin-test-secret"
    SQLALCHEMY_DATABASE_URI = "sqlite:///:memory:"
    SQLALCHEMY_TRACK_MODIFICATIONS = False
    TESTING = True
    ADMIN_USERNAME = "seed-admin-test"
    ADMIN_PASSWORD = "replacement-admin-password"


def _seed_admin_app():
    app = create_app(SeedAdminTestConfig)
    with app.app_context():
        db.create_all()
        db.session.add(User(
            username="seed-admin-test",
            password_hash=generate_password_hash("existing-admin-password"),
            api_token="existing-token-digest",
            biometric_credential_hash="existing-biometric-digest",
            role=User.ROLE_ADMIN,
            is_active=True,
        ))
        db.session.commit()
    return app


def test_seed_admin_preserves_existing_credentials_without_explicit_reset():
    app = _seed_admin_app()
    result = app.test_cli_runner().invoke(args=["seed-admin"])
    assert result.exit_code == 0, result.output
    with app.app_context():
        user = User.query.filter_by(username="seed-admin-test").one()
        assert check_password_hash(user.password_hash, "existing-admin-password")
        assert user.api_token == "existing-token-digest"
        assert user.biometric_credential_hash == "existing-biometric-digest"


def test_seed_admin_reset_requires_explicit_cli_flag_and_invalidates_credentials():
    app = _seed_admin_app()
    result = app.test_cli_runner().invoke(args=["seed-admin", "--reset"])
    assert result.exit_code == 0, result.output
    with app.app_context():
        user = User.query.filter_by(username="seed-admin-test").one()
        assert check_password_hash(user.password_hash, "replacement-admin-password")
        assert user.api_token is None
        assert user.api_last_activity_at is None
        assert user.biometric_credential_hash is None

