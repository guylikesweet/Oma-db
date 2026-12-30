import hashlib

from app import create_app, db
from app.models import CustomerAccount, Sale, SalePayment, User


class CustomerLedgerConfig:
    SECRET_KEY = "customer-ledger-test-secret"
    SQLALCHEMY_DATABASE_URI = "sqlite:///:memory:"
    SQLALCHEMY_TRACK_MODIFICATIONS = False
    SESSION_COOKIE_SECURE = False
    TESTING = True


def _install_annie_system_account():
    # Unit-test schemas use db.create_all() rather than Alembic. Mirror the
    # non-login identity installed by the production Annie migration.
    if User.query.filter_by(username="__annie__").first() is None:
        db.session.add(User(
            username="__annie__",
            password_hash="!system-account-disabled!",
            role=User.ROLE_STAFF,
            is_active=False,
            is_primary_admin=False,
            is_system=True,
        ))
        db.session.flush()


def _customer_client():
    app = create_app(CustomerLedgerConfig)
    token = "customer-ledger-test-token"
    with app.app_context():
        db.create_all()
        _install_annie_system_account()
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


def test_sale_overpayment_is_carried_to_customer_deposit_ledger():
    app = create_app(CustomerLedgerConfig)
    token = "customer-overpay-test-token"
    with app.app_context():
        db.create_all()
        _install_annie_system_account()
        user_id = db.session.execute(User.__table__.insert().values(
            username="customer-overpay-user",
            password_hash="not-used",
            api_token=hashlib.sha256(token.encode()).hexdigest(),
            role=User.ROLE_STAFF,
            is_active=True,
        ).returning(User.id)).scalar_one()
        sale_id = db.session.execute(Sale.__table__.insert().values(
            order_id="OMB-OVERPAY-1",
            customer_name="Bola Ade",
            customer_phone="08040000000",
            order_status="New",
            sale_type="preorder",
            subtotal_amount=1000,
            total_amount=1000,
            payment_status="Partially Paid",
        ).returning(Sale.id)).scalar_one()
        db.session.execute(SalePayment.__table__.insert().values(
            sale_id=sale_id,
            amount=400,
            received_at=__import__("datetime").datetime.utcnow(),
            transaction_reference="PREVIOUS-400",
            payment_method="bank_transfer",
            verified_at=__import__("datetime").datetime.utcnow(),
            verified_by_user_id=user_id,
            created_by_user_id=user_id,
        ))
        db.session.commit()

    client = app.test_client()
    response = client.post(
        f"/api/v1/sales/{sale_id}/payments",
        headers={"Authorization": "Bearer " + token},
        json={
            "amount": "800.00",
            "transaction_reference": "OVERPAY-800",
            "verification_confirmed": True,
        },
    )
    assert response.status_code == 201
    body = response.get_json()
    assert body["outstanding"] == 0.0
    assert body["customer_deposit_added"] == 200.0

    customers = client.get(
        "/api/v1/customers?q=Bola",
        headers={"Authorization": "Bearer " + token},
    )
    assert customers.status_code == 200
    account = customers.get_json()[0]
    assert account["available_deposit"] == 200.0


def test_customer_account_can_be_created_without_a_sale():
    app = create_app(CustomerLedgerConfig)
    token = "standalone-customer-test-token"
    with app.app_context():
        db.create_all()
        db.session.execute(User.__table__.insert().values(
            username="standalone-customer-user",
            password_hash="not-used",
            api_token=hashlib.sha256(token.encode()).hexdigest(),
            role=User.ROLE_STAFF,
            is_active=True,
        ))
        db.session.commit()

    client = app.test_client()
    response = client.post(
        "/api/v1/customers",
        headers={"Authorization": "Bearer " + token},
        json={
            "name": "Chika Nwosu",
            "phone": "08050000000",
            "city": "Ado-Ekiti",
            "state": "Ekiti",
        },
    )
    assert response.status_code == 201
    body = response.get_json()
    assert body["name"] == "Chika Nwosu"
    assert body["ledger"] == []
    assert body["amount_owed"] == 0.0
