from datetime import datetime, timedelta
from decimal import Decimal
from types import SimpleNamespace

import pytest

from app.models import ShipmentBatch
from app.services.payments import PaymentError, build_batch_payment_reminders


def _sale(sale_id, phone, subtotal, paid, qty, estimate=0):
    item = SimpleNamespace(qty=qty, product=SimpleNamespace(name="Test product"))
    payment_rows = [SimpleNamespace(amount=Decimal(str(paid)))] if paid else []
    return SimpleNamespace(
        id=sale_id,
        order_id=f"OMB-{sale_id}",
        is_stock_sale=False,
        order_status="New",
        customer_phone=phone,
        customer_name="Ada",
        subtotal_amount=Decimal(str(subtotal)),
        estimated_shipping_cost=Decimal(str(estimate)),
        estimated_shipping_sea=None,
        estimated_shipping_air=None,
        payments=payment_rows,
        items=[item],
    )


def test_batch_payment_reminders_require_35_days():
    created = datetime(2026, 1, 1)
    batch = SimpleNamespace(
        status=ShipmentBatch.STATUS_IN_TRANSIT,
        is_air=False,
        created_at=created,
        sales=[],
    )
    with pytest.raises(PaymentError, match="35 days"):
        build_batch_payment_reminders(batch, now=created + timedelta(days=34))



@pytest.mark.parametrize(
    "offset,allowed",
    [
        (timedelta(days=35) - timedelta(microseconds=1), False),
        (timedelta(days=35), True),
        (timedelta(days=35) + timedelta(microseconds=1), True),
    ],
)
def test_batch_payment_reminder_exact_35_day_boundary(offset, allowed):
    created = datetime(2026, 1, 1, 12, 0, 0)
    batch = SimpleNamespace(
        status=ShipmentBatch.STATUS_IN_TRANSIT,
        is_air=False,
        created_at=created,
        sales=[],
    )
    if allowed:
        assert build_batch_payment_reminders(batch, now=created + offset) == []
    else:
        with pytest.raises(PaymentError, match="35 days"):
            build_batch_payment_reminders(batch, now=created + offset)


def test_batch_payment_reminder_is_unavailable_when_batch_is_not_in_transit():
    created = datetime(2026, 1, 1)
    batch = SimpleNamespace(
        status=ShipmentBatch.STATUS_ARRIVED,
        is_air=False,
        created_at=created,
        sales=[],
    )
    with pytest.raises(PaymentError, match="in transit"):
        build_batch_payment_reminders(batch, now=created + timedelta(days=90))


def test_batch_payment_reminders_merge_normalized_phone_within_one_batch():
    created = datetime(2026, 1, 1)
    batch = SimpleNamespace(
        status=ShipmentBatch.STATUS_IN_TRANSIT,
        is_air=False,
        created_at=created,
        sales=[
            _sale(1, "08012345678", 20000, 5000, 2, 1500),
            _sale(2, "+234 801 234 5678", 10000, 10000, 1, 700),
            _sale(3, "", 5000, 0, 1, 200),
        ],
    )
    notices = build_batch_payment_reminders(batch, now=created + timedelta(days=35))
    assert len(notices) == 1
    notice = notices[0]
    assert notice["phone"] == "2348012345678"
    assert notice["sale_ids"] == [1, 2]
    assert notice["piece_count"] == 3
    assert notice["product_outstanding"] == 15000
    assert notice["estimated_shipping"] == 2200
    assert notice["daily_demurrage"] == 450
    assert "5 days" in notice["message"]
    assert "day 6" in notice["message"]


def test_same_customer_in_different_batches_gets_separate_notices():
    created = datetime(2026, 1, 1)
    first = SimpleNamespace(
        status=ShipmentBatch.STATUS_IN_TRANSIT,
        is_air=False,
        created_at=created,
        sales=[_sale(1, "08012345678", 10000, 0, 1)],
    )
    second = SimpleNamespace(
        status=ShipmentBatch.STATUS_IN_TRANSIT,
        is_air=False,
        created_at=created,
        sales=[_sale(2, "2348012345678", 15000, 5000, 2)],
    )
    now = created + timedelta(days=46)
    one = build_batch_payment_reminders(first, now=now)
    two = build_batch_payment_reminders(second, now=now)
    assert len(one) == len(two) == 1
    assert one[0]["sale_ids"] == [1]
    assert two[0]["sale_ids"] == [2]
    assert one[0]["phone"] == two[0]["phone"]



def test_first_payment_minimum_uses_supplier_cost_plus_packing_and_excludes_shipping():
    from app.api import _first_payment_minimum

    sale = SimpleNamespace(is_stock_sale=False, items=[
        SimpleNamespace(supplier_cost=Decimal("5500"), packing_cost=Decimal("600"), qty=1),
        SimpleNamespace(supplier_cost=Decimal("2400"), packing_cost=Decimal("400"), qty=1),
    ])
    # 5,500 + 600 + 2,400 + 400 = 8,900; rounded to nearest thousand.
    assert _first_payment_minimum(sale) == Decimal("9000")


def test_first_payment_minimum_uses_supplier_cost_not_landed_cost():
    from app.api import _first_payment_minimum

    item = SimpleNamespace(
        supplier_cost=Decimal("5000"), packing_cost=Decimal("500"),
        unit_cost=Decimal("12000"), qty=2,
    )
    sale = SimpleNamespace(is_stock_sale=False, items=[item])
    assert _first_payment_minimum(sale) == Decimal("11000")


def test_first_payment_minimum_does_not_500_when_legacy_packing_rate_is_missing(monkeypatch):
    import app.api as api

    from app import create_app

    class TestConfig:
        SECRET_KEY = "test-secret"
        SQLALCHEMY_DATABASE_URI = "sqlite:///:memory:"
        SQLALCHEMY_TRACK_MODIFICATIONS = False
        TESTING = True

    app = create_app(TestConfig)
    monkeypatch.setattr(api, "get_rate_per_kg", lambda: (_ for _ in ()).throw(RuntimeError("settings unavailable")))
    item = SimpleNamespace(
        supplier_cost=Decimal("5500"), packing_cost=None,
        unit_cost=Decimal("9000"), line_weight_kg=Decimal("2"), qty=1,
        product=None, id=77,
    )
    sale = SimpleNamespace(id=123, is_stock_sale=False, items=[item])
    with app.app_context():
        assert api._first_payment_minimum(sale) == Decimal("6000")


def test_first_payment_minimum_is_zero_for_stock_sales():
    from app.api import _first_payment_minimum

    sale = SimpleNamespace(is_stock_sale=True, items=[
        SimpleNamespace(supplier_cost=Decimal("5000"), packing_cost=Decimal("500"), qty=1)
    ])
    assert _first_payment_minimum(sale) == Decimal("0")


def test_partial_order_can_receive_server_order_receipt_after_verified_payment():
    from app.services.invoices import receipt_block_reason

    sale = SimpleNamespace(
        order_status="New",
        payment_status="Partially Paid",
        payments=[SimpleNamespace(amount=Decimal("5000"))],
    )
    assert receipt_block_reason(sale) is None


def test_batch_reminders_use_the_batch_transport_estimate():
    created = datetime(2026, 1, 1)
    sale = _sale(9, "08012345678", 10000, 0, 1, estimate=100)
    sale.estimated_shipping_sea = Decimal("1200")
    sale.estimated_shipping_air = Decimal("3400")
    sea = SimpleNamespace(
        status=ShipmentBatch.STATUS_IN_TRANSIT,
        is_air=False,
        created_at=created,
        sales=[sale],
    )
    air = SimpleNamespace(
        status=ShipmentBatch.STATUS_IN_TRANSIT,
        is_air=True,
        created_at=created,
        sales=[sale],
    )
    now = created + timedelta(days=35)
    assert build_batch_payment_reminders(sea, now=now)[0]["estimated_shipping"] == 1200
    assert build_batch_payment_reminders(air, now=now)[0]["estimated_shipping"] == 3400


def test_voided_duplicate_payment_does_not_reduce_outstanding_balance():
    from app.services.payments import _paid, _balance

    sale = SimpleNamespace(
        subtotal_amount=Decimal("11000"),
        payments=[
            SimpleNamespace(amount=Decimal("11000"), voided_at=None),
            SimpleNamespace(amount=Decimal("11000"), voided_at=datetime(2026, 11, 29)),
        ],
    )
    assert _paid(sale) == Decimal("11000")
    assert _balance(sale) == Decimal("0")


def test_voided_only_payment_leaves_full_product_balance():
    from app.services.payments import _paid, _balance

    sale = SimpleNamespace(
        subtotal_amount=Decimal("11000"),
        payments=[SimpleNamespace(amount=Decimal("11000"), voided_at=datetime(2026, 11, 29))],
    )
    assert _paid(sale) == Decimal("0")
    assert _balance(sale) == Decimal("11000")


def test_voided_only_payment_does_not_unlock_order_receipt():
    from app.services.invoices import receipt_block_reason

    sale = SimpleNamespace(
        order_status="New",
        payment_status="Pending",
        payments=[SimpleNamespace(amount=Decimal("11000"), voided_at=datetime(2026, 11, 29))],
    )
    assert receipt_block_reason(sale) == "A receipt is available after the first verified payment is recorded."

class PaymentApiTestConfig:
    SECRET_KEY = "payment-api-test-secret"
    SQLALCHEMY_DATABASE_URI = "sqlite:///:memory:"
    SQLALCHEMY_TRACK_MODIFICATIONS = False
    TESTING = True
    RATELIMIT_ENABLED = False


def _payment_api_client():
    import hashlib
    from sqlalchemy import text
    from app import create_app, db

    app = create_app(PaymentApiTestConfig)
    token = "payment-route-staff-token"
    admin_token = "payment-route-admin-token"
    with app.app_context():
        db.create_all()
        # SQLite does not autoincrement a BIGINT primary key like PostgreSQL
        # does; mirror the production identity cursor for ORM change-feed writes.
        db.session.execute(text("DROP TABLE mobile_changes"))
        db.session.execute(text("""
            CREATE TABLE mobile_changes (
                sequence INTEGER PRIMARY KEY AUTOINCREMENT,
                entity_type VARCHAR(50) NOT NULL,
                entity_id VARCHAR(100) NOT NULL,
                operation VARCHAR(20) NOT NULL,
                payload JSON,
                created_at DATETIME NOT NULL
            )
        """))
        db.session.execute(text("""
            INSERT INTO users (username, password_hash, api_token, role, is_active)
            VALUES ('payment-route-staff', 'unused', :token_hash, 'staff', TRUE)
        """), {"token_hash": hashlib.sha256(token.encode()).hexdigest()})
        db.session.execute(text("""
            INSERT INTO users (username, password_hash, api_token, role, is_active, is_primary_admin)
            VALUES ('payment-route-admin', 'unused', :token_hash, 'admin', TRUE, TRUE)
        """), {"token_hash": hashlib.sha256(admin_token.encode()).hexdigest()})
        db.session.execute(text("""
            INSERT INTO users (username, password_hash, role, is_active, is_system)
            VALUES ('annie-system', 'unused', 'staff', TRUE, TRUE)
        """))
        db.session.execute(text("""
            INSERT INTO products (name, sku, supplier_cost, selling_price, stock)
            VALUES ('Preorder item', 'PAY-001', 4000, 20000, 0)
        """))
        product_id = db.session.execute(text("SELECT id FROM products WHERE sku = 'PAY-001'")).scalar_one()
        sale_ids = []
        for suffix in ("A", "B"):
            result = db.session.execute(text("""
                INSERT INTO sales (order_id, customer_name, customer_phone, customer_address,
                    sale_type, order_status, payment_status, subtotal_amount, total_amount)
                VALUES (:order_id, :customer_name, '08000000000', 'Test address',
                    'preorder', 'New', 'Pending', 20000, 20000)
            """), {"order_id": "OMB-PAY-" + suffix, "customer_name": "Payment customer " + suffix})
            sale_id = result.lastrowid
            db.session.execute(text("""
                INSERT INTO sale_items (sale_id, product_id, qty, unit_price, supplier_cost, packing_cost)
                VALUES (:sale_id, :product_id, 1, 20000, 4000, 500)
            """), {"sale_id": sale_id, "product_id": product_id})
            sale_ids.append(sale_id)
        db.session.commit()
    return app.test_client(), {"Authorization": "Bearer " + token}, sale_ids, {"Authorization": "Bearer " + admin_token}

def test_payment_api_enforces_minimum_duplicate_scope_overpayment_precision_and_stage_cap():
    client, headers, sale_ids, _admin_headers = _payment_api_client()
    first_sale, second_sale = sale_ids

    too_small = client.post(f"/api/v1/sales/{first_sale}/payments", headers=headers, json={
        "amount": "4000.00", "transaction_reference": "PAY-REF-LOW",
        "session_id": "PAY-SESSION-LOW", "verification_confirmed": True,
    })
    assert too_small.status_code == 400
    assert "at least ₦5,000" in too_small.get_json()["error"]

    payload = {
        "amount": "5000.00", "transaction_reference": "PAY-REF-001",
        "session_id": "PAY-SESSION-001", "verification_confirmed": True,
    }
    created = client.post(f"/api/v1/sales/{first_sale}/payments", headers=headers, json=payload)
    assert created.status_code == 201
    duplicate = client.post(f"/api/v1/sales/{first_sale}/payments", headers=headers, json=payload)
    assert duplicate.status_code == 200
    assert duplicate.get_json()["duplicate"] is True

    cross_sale_duplicate = client.post(f"/api/v1/sales/{second_sale}/payments", headers=headers, json=payload)
    assert cross_sale_duplicate.status_code == 409
    assert "already been used" in cross_sale_duplicate.get_json()["error"]
    cross_sale_session_duplicate = client.post(f"/api/v1/sales/{second_sale}/payments", headers=headers, json={
        "amount": "5000.00", "transaction_reference": "PAY-REF-SESSION-DUP",
        "session_id": "PAY-SESSION-001", "verification_confirmed": True,
    })
    assert cross_sale_session_duplicate.status_code == 409

    bad_precision = client.post(f"/api/v1/sales/{first_sale}/payments", headers=headers, json={
        "amount": "1.001", "transaction_reference": "PAY-REF-PRECISION",
        "verification_confirmed": True,
    })
    assert bad_precision.status_code == 400

    overpayment = client.post(f"/api/v1/sales/{first_sale}/payments", headers=headers, json={
        "amount": "15000.01", "transaction_reference": "PAY-REF-OVER",
        "verification_confirmed": True,
    })
    assert overpayment.status_code == 400
    assert "outstanding product balance" in overpayment.get_json()["error"]

    for index in (2, 3):
        response = client.post(f"/api/v1/sales/{first_sale}/payments", headers=headers, json={
            "amount": "5000.00", "transaction_reference": f"PAY-REF-{index:03d}",
            "session_id": f"PAY-SESSION-{index:03d}", "verification_confirmed": True,
        })
        assert response.status_code == 201
    fourth_stage = client.post(f"/api/v1/sales/{first_sale}/payments", headers=headers, json={
        "amount": "1000.00", "transaction_reference": "PAY-REF-004",
        "verification_confirmed": True,
    })
    assert fourth_stage.status_code == 400
    assert "maximum of three active payment stages" in fourth_stage.get_json()["error"]


def test_payment_void_requires_admin_reason_and_preserves_audited_history():
    from app import db
    from app.models import AuditLog, SalePayment

    client, staff_headers, sale_ids, admin_headers = _payment_api_client()
    sale_id = sale_ids[0]
    payment = client.post(
        f"/api/v1/sales/{sale_id}/payments",
        headers=staff_headers,
        json={
            "amount": "5000.00",
            "transaction_reference": "PAY-VOID-REF-001",
            "session_id": "PAY-VOID-SESSION-001",
            "verification_confirmed": True,
        },
    )
    assert payment.status_code == 201
    payment_id = payment.get_json()["payment"]["id"]

    denied = client.post(
        f"/api/v1/sales/{sale_id}/payments/{payment_id}/void",
        headers=staff_headers,
        json={"reason": "Incorrect entry made"},
    )
    assert denied.status_code == 403

    short_reason = client.post(
        f"/api/v1/sales/{sale_id}/payments/{payment_id}/void",
        headers=admin_headers,
        json={"reason": "mistake"},
    )
    assert short_reason.status_code == 400

    voided = client.post(
        f"/api/v1/sales/{sale_id}/payments/{payment_id}/void",
        headers=admin_headers,
        json={"reason": "Bank transfer was matched to the wrong customer order."},
    )
    assert voided.status_code == 200
    payload = voided.get_json()
    assert payload["amount_paid"] == 0
    assert payload["outstanding"] == 20000
    assert payload["payment_status"] == "Pending"

    repeated = client.post(
        f"/api/v1/sales/{sale_id}/payments/{payment_id}/void",
        headers=admin_headers,
        json={"reason": "Attempted a second correction."},
    )
    assert repeated.status_code == 409

    with client.application.app_context():
        stored = db.session.get(SalePayment, payment_id)
        assert stored is not None
        assert stored.voided_at is not None
        assert stored.void_reason == "Bank transfer was matched to the wrong customer order."
        audit = AuditLog.query.filter_by(action="sale.payment.voided", target_id=str(sale_id)).one()
        assert "wrong customer order" in audit.details_json


def test_batch_arrival_operation_replay_does_not_apply_arrival_twice(monkeypatch):
    from types import SimpleNamespace
    import app.api as api
    from app import db
    from app.models import ShipmentBatch

    client, staff_headers, _sale_ids, admin_headers = _payment_api_client()
    with client.application.app_context():
        batch = ShipmentBatch(
            name="Idempotent arrival batch",
            transport_mode=ShipmentBatch.MODE_SEA,
            status=ShipmentBatch.STATUS_IN_TRANSIT,
        )
        db.session.add(batch)
        db.session.commit()
        batch_id = batch.id

    calls = []
    monkeypatch.setattr(api, "mark_arrived", lambda batch_id, commit=False: calls.append(batch_id) or SimpleNamespace(id=batch_id))
    monkeypatch.setattr(api, "_batch_json", lambda batch: {"id": batch.id, "status": "Arrived"})
    monkeypatch.setattr(api, "flush_outbox", lambda: 0)

    denied = client.post(
        f"/api/v1/batches/{batch_id}/arrive",
        headers=staff_headers,
        json={"operation_id": "arrival-operation-001"},
    )
    assert denied.status_code == 403

    first = client.post(
        f"/api/v1/batches/{batch_id}/arrive",
        headers=admin_headers,
        json={"operation_id": "arrival-operation-001"},
    )
    replay = client.post(
        f"/api/v1/batches/{batch_id}/arrive",
        headers=admin_headers,
        json={"operation_id": "arrival-operation-001"},
    )
    assert first.status_code == replay.status_code == 200
    assert first.get_json() == replay.get_json() == {"id": batch_id, "status": "Arrived"}
    assert calls == [batch_id]


def test_delivery_status_replay_and_repeated_transition_do_not_duplicate_history(monkeypatch):
    import app.api as api
    from app import db
    from app.models import Delivery, DeliveryStatusEvent, Sale

    client, staff_headers, sale_ids, _admin_headers = _payment_api_client()
    sale_id = sale_ids[0]
    with client.application.app_context():
        sale = db.session.get(Sale, sale_id)
        sale.shipping_payment_settled = True
        delivery = Delivery(method="Dispatch", status=Delivery.STATUS_PENDING)
        db.session.add(delivery)
        db.session.flush()
        delivery_id = delivery.id
        sale.delivery_id = delivery_id
        db.session.commit()

    monkeypatch.setattr(api, "record_audit", lambda *args, **kwargs: None)
    monkeypatch.setattr(api, "_delivery_json", lambda delivery: {"id": delivery.id, "status": delivery.status})
    monkeypatch.setattr(api, "flush_outbox", lambda: 0)

    def update(status, operation_id, **extra):
        payload = {"status": status, "operation_id": operation_id, **extra}
        return client.post(
            f"/api/v1/deliveries/{delivery_id}/status",
            headers=staff_headers,
            json=payload,
        )

    first = update("Out for Delivery", "delivery-status-001")
    same_status = update("Out for Delivery", "delivery-status-002")
    assert first.status_code == same_status.status_code == 200

    missing_proof = update("Delivered", "delivery-status-003", recipient_name="Ada Customer")
    assert missing_proof.status_code == 400
    assert "Proof of delivery" in missing_proof.get_json()["error"]

    delivered = update(
        "Delivered", "delivery-status-004",
        recipient_name="Ada Customer", proof_reference="POD-DELIVERY-004",
    )
    delivered_replay = update(
        "Delivered", "delivery-status-004",
        recipient_name="Ada Customer", proof_reference="POD-DELIVERY-004",
    )
    assert delivered.status_code == delivered_replay.status_code == 200

    returned = update(
        "Returned", "delivery-status-005",
        failure_reason="Recipient unavailable at the delivery address.",
    )
    assert returned.status_code == 200

    with client.application.app_context():
        delivery = db.session.get(Delivery, delivery_id)
        sale = db.session.get(Sale, sale_id)
        events = DeliveryStatusEvent.query.filter_by(delivery_id=delivery_id).order_by(DeliveryStatusEvent.id).all()
        assert delivery.status == Delivery.STATUS_RETURNED
        assert delivery.failure_reason == "Recipient unavailable at the delivery address."
        assert sale.order_status == "Shipped"
        # This fixture creates the delivery row directly; the route's create-delivery
        # endpoint owns the initial Pending event. Only status transitions belong here.
        assert [event.to_status for event in events] == [
            Delivery.STATUS_OUT_FOR_DELIVERY,
            Delivery.STATUS_DELIVERED, Delivery.STATUS_RETURNED,
        ]
        assert events[-1].note == "Recipient unavailable at the delivery address."


def test_delivery_creation_replay_does_not_assign_a_sale_twice(monkeypatch):
    import app.api as api
    from app import db
    from app.models import Delivery, Sale

    client, staff_headers, sale_ids, _admin_headers = _payment_api_client()
    sale_id = sale_ids[0]
    with client.application.app_context():
        sale = db.session.get(Sale, sale_id)
        sale.shipping_payment_settled = True
        db.session.commit()

    monkeypatch.setattr(api, "record_audit", lambda *args, **kwargs: None)
    monkeypatch.setattr(api, "_delivery_json", lambda delivery: {"id": delivery.id, "status": delivery.status})
    monkeypatch.setattr(api, "flush_outbox", lambda: 0)
    payload = {
        "operation_id": "delivery-create-replay-001",
        "sale_ids": [sale_id],
        "method": "Dispatch",
        "delivery_address": "Test address",
    }
    first = client.post("/api/v1/deliveries", headers=staff_headers, json=payload)
    replay = client.post("/api/v1/deliveries", headers=staff_headers, json=payload)
    assert first.status_code == replay.status_code == 201
    assert first.get_json() == replay.get_json()
    delivery_id = first.get_json()["id"]

    different_operation = client.post(
        "/api/v1/deliveries",
        headers=staff_headers,
        json={**payload, "operation_id": "delivery-create-replay-002"},
    )
    assert different_operation.status_code == 400
    assert "already assigned" in different_operation.get_json()["error"]

    with client.application.app_context():
        assert Delivery.query.filter_by(id=delivery_id).count() == 1
        assert Delivery.query.count() == 1
        assert db.session.get(Sale, sale_id).delivery_id == delivery_id


def test_rejected_payment_attempts_leave_the_ledger_and_balance_unchanged():
    """Validation failures must be side-effect free, not merely return an error."""
    from app import db
    from app.models import SalePayment, Sale

    client, headers, sale_ids, _admin_headers = _payment_api_client()
    first_sale, second_sale = sale_ids

    def payment_count(sale_id):
        with client.application.app_context():
            return SalePayment.query.filter_by(sale_id=sale_id).count()

    def paid_total(sale_id):
        with client.application.app_context():
            sale = db.session.get(Sale, sale_id)
            return sum(
                (row.amount for row in sale.payments if row.voided_at is None),
                Decimal("0"),
            )

    invalid_attempts = [
        (first_sale, {
            "amount": "4999.99", "transaction_reference": "SIDE-EFFECT-MIN",
            "verification_confirmed": True,
        }, 400),
        (first_sale, {
            "amount": "5000.001", "transaction_reference": "SIDE-EFFECT-PRECISION",
            "verification_confirmed": True,
        }, 400),
        (first_sale, {
            "amount": "20000.01", "transaction_reference": "SIDE-EFFECT-OVER",
            "verification_confirmed": True,
        }, 400),
    ]
    for sale_id, payload, expected_status in invalid_attempts:
        response = client.post(
            f"/api/v1/sales/{sale_id}/payments",
            headers=headers,
            json=payload,
        )
        assert response.status_code == expected_status
        assert payment_count(first_sale) == 0
        assert payment_count(second_sale) == 0
        assert paid_total(first_sale) == Decimal("0")
        assert paid_total(second_sale) == Decimal("0")

    valid = {
        "amount": "5000.00",
        "transaction_reference": "SIDE-EFFECT-DUPLICATE",
        "session_id": "SIDE-EFFECT-SESSION",
        "verification_confirmed": True,
    }
    created = client.post(
        f"/api/v1/sales/{first_sale}/payments",
        headers=headers,
        json=valid,
    )
    assert created.status_code == 201
    assert payment_count(first_sale) == 1
    assert paid_total(first_sale) == Decimal("5000.00")

    cross_sale_duplicate = client.post(
        f"/api/v1/sales/{second_sale}/payments",
        headers=headers,
        json=valid,
    )
    assert cross_sale_duplicate.status_code == 409
    assert payment_count(first_sale) == 1
    assert payment_count(second_sale) == 0
    assert paid_total(first_sale) == Decimal("5000.00")
    assert paid_total(second_sale) == Decimal("0")
