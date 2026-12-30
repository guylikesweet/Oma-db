import hashlib

from app import create_app, db
from app.models import CustomerAccount, User


class CustomerLedgerConfig:
    SECRET_KEY = "customer-ledger-test-secret"
    SQLALCHEMY_DATABASE_URI = "sqlite:///:memory:"
    SQLALCHEMY_TRACK_MODIFICATIONS = False
    SESSION_COOKIE_SECURE = False
    TESTING = True


def _customer_client():
    app = create_app(CustomerLedgerConfig)
    token = "customer-ledger-test-token"
    with app.app_context():
        db.create_all()
        db.session.execute(User.__table__.insert().values(
            username="customer-ledger-user",
            password_hash="not-used",
            api_token=hashlib.sha256(token.encode()).hexdigest(),
            role=User.ROLE_STAFF,
            is_active=True,
        ))
        customer_id = db.session.execute(CustomerAccount.__table__.insert().values(
            name="Ada Okafor",
            normalized_name="ada okafor",
            phone="08030000000",
        ).returning(CustomerAccount.id)).scalar_one()
        db.session.commit()
    return app.test_client(), {"Authorization": "Bearer " + token}, customer_id


def test_customer_ledger_records_deposits_and_company_credit_independently():
    client, headers, customer_id = _customer_client()

    deposit = client.post(
        f"/api/v1/customers/{customer_id}/ledger",
        headers=headers,
        json={"entry_type": "deposit", "amount": "12000.00", "reference": "DEP-ADA-1"},
    )
    assert deposit.status_code == 201
    assert deposit.get_json()["available_deposit"] == 12000.0

    credit = client.post(
        f"/api/v1/customers/{customer_id}/ledger",
        headers=headers,
        json={"entry_type": "credit", "amount": "5000.00", "reference": "CR-ADA-1"},
    )
    assert credit.status_code == 201
    body = credit.get_json()
    assert body["deposit_total"] == 12000.0
    assert body["credit_granted_total"] == 5000.0
    assert body["available_deposit"] == 7000.0
    assert body["amount_owed"] == 0.0
    assert len(body["ledger"]) == 2


def test_customer_credit_can_exceed_deposits_and_reports_amount_owed():
    client, headers, customer_id = _customer_client()

    response = client.post(
        f"/api/v1/customers/{customer_id}/ledger",
        headers=headers,
        json={"entry_type": "credit", "amount": "18500.00", "reference": "CR-ADA-2"},
    )
    assert response.status_code == 201
    body = response.get_json()
    assert body["available_deposit"] == 0.0
    assert body["amount_owed"] == 18500.0


def test_customer_ledger_rejects_invalid_or_duplicate_entries():
    client, headers, customer_id = _customer_client()

    invalid = client.post(
        f"/api/v1/customers/{customer_id}/ledger",
        headers=headers,
        json={"entry_type": "deposit", "amount": "-1", "reference": "BAD-1"},
    )
    assert invalid.status_code == 400

    first = client.post(
        f"/api/v1/customers/{customer_id}/ledger",
        headers=headers,
        json={"entry_type": "deposit", "amount": "100", "reference": "DUP-1"},
    )
    duplicate = client.post(
        f"/api/v1/customers/{customer_id}/ledger",
        headers=headers,
        json={"entry_type": "deposit", "amount": "100", "reference": "DUP-1"},
    )
    assert first.status_code == 201
    assert duplicate.status_code == 409
