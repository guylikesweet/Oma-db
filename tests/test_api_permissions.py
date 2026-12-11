import hashlib

from sqlalchemy import text

from app import create_app, db


class TestConfig:
    SECRET_KEY = "permission-test-secret"
    SQLALCHEMY_DATABASE_URI = "sqlite:///:memory:"
    SQLALCHEMY_TRACK_MODIFICATIONS = False
    TESTING = True


def _staff_client():
    app = create_app(TestConfig)
    with app.app_context():
        db.create_all()
        token = "staff-permission-test-token"
        db.session.execute(text("""
            INSERT INTO users (username, password_hash, api_token, role, is_active)
            VALUES ('permission-staff', 'unused', :token_hash, 'staff', TRUE)
        """), {"token_hash": hashlib.sha256(token.encode()).hexdigest()})
        db.session.commit()
    return app.test_client(), {"Authorization": "Bearer staff-permission-test-token"}


def test_staff_cannot_access_admin_only_api_mutations():
    client, headers = _staff_client()
    admin_only_requests = [
        ("/api/v1/monthly-shipping-rates", {}),
        ("/api/v1/settings", {}),
        ("/api/v1/users", {"username": "another", "password": "long-enough-password"}),
        ("/api/v1/sales/1/payments/1/void", {"reason": "Incorrect payment entry"}),
        ("/api/v1/batches/1/arrive", {"operation_id": "staff-arrival-attempt"}),
        ("/api/v1/admin/clear-test-data", {"confirmation": "not-the-confirmation"}),
    ]

    for path, payload in admin_only_requests:
        response = client.post(path, json=payload, headers=headers)
        assert response.status_code == 403, f"staff unexpectedly accessed {path}: {response.get_data(as_text=True)}"


def test_staff_can_access_regular_sales_api_without_admin_privileges():
    client, headers = _staff_client()

    response = client.get("/api/v1/sales", headers=headers)

    assert response.status_code == 200
    assert response.get_json() == []
