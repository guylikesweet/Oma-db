import hashlib
from datetime import datetime, timedelta

from sqlalchemy import text

from app import create_app, db
from app.models import ChatMessage, MobileOperation, NotificationOutbox, PushDevice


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
            INSERT INTO users (
                username, password_hash, api_token, role, is_active,
                is_primary_admin, is_system
            )
            VALUES ('permission-staff', 'unused', :token_hash, 'staff', TRUE, FALSE, FALSE)
        """), {"token_hash": hashlib.sha256(token.encode()).hexdigest()})
        db.session.commit()
    return app.test_client(), {"Authorization": "Bearer staff-permission-test-token"}


def test_staff_cannot_access_admin_only_api_mutations():
    client, headers = _staff_client()
    admin_only_requests = [
        ("POST", "/api/v1/monthly-shipping-rates", {}),
        ("PATCH", "/api/v1/monthly-shipping-rates/1", {}),
        ("POST", "/api/v1/monthly-air-rates", {}),
        ("PATCH", "/api/v1/monthly-air-rates/1", {}),
        ("POST", "/api/v1/courier-rates", {}),
        ("PATCH", "/api/v1/courier-rates/1", {}),
        ("GET", "/api/v1/users", {}),
        ("GET", "/api/v1/audit", {}),
        ("GET", "/api/v1/annie/private-chat", {}),
        ("GET", "/api/v1/chat/diagnostic", {}),
        ("POST", "/api/v1/annie/private-chat", {"content": "attempt private prompt"}),
        ("POST", "/api/v1/products/cost-calculator", {"supplier_cost": 1000}),
        ("POST", "/api/v1/settings", {}),
        ("POST", "/api/v1/users", {"username": "another", "password": "long-enough-password"}),
        ("DELETE", "/api/v1/users/1", {}),
        ("POST", "/api/v1/sales/1/payments/1/void", {"reason": "Incorrect payment entry"}),
        ("POST", "/api/v1/batches/1/arrive", {"operation_id": "staff-arrival-attempt"}),
        ("POST", "/api/v1/batches/1/undo-arrival", {"operation_id": "staff-undo-arrival"}),
        ("DELETE", "/api/v1/admin/sales/1", {}),
        ("DELETE", "/api/v1/admin/batches/1", {}),
        ("POST", "/api/v1/admin/clear-test-data", {"confirmation": "not-the-confirmation"}),
    ]

    for method, path, payload in admin_only_requests:
        response = client.open(path, method=method, json=payload, headers=headers)
        assert response.status_code == 403, f"staff unexpectedly accessed {path}: {response.get_data(as_text=True)}"


def test_staff_can_access_regular_sales_api_without_admin_privileges():
    client, headers = _staff_client()

    response = client.get("/api/v1/sales", headers=headers)

    assert response.status_code == 200
    assert response.get_json() == []


def test_staff_product_response_does_not_disclose_internal_cost_or_profit():
    client, headers = _staff_client()
    with client.application.app_context():
        db.session.execute(text("""
            INSERT INTO products (name, sku, supplier_cost, cost, selling_price, stock)
            VALUES ('Confidential cost product', 'COST-PRIVATE', 4000, 6500, 10000, 5)
        """))
        db.session.commit()

    response = client.get("/api/v1/products", headers=headers)

    assert response.status_code == 200
    product = next(row for row in response.get_json() if row["sku"] == "COST-PRIVATE")
    assert product["cost"] is None
    assert product["supplier_cost"] is None
    assert product["inbound_shipping_cost"] is None
    assert product["landed_cost"] is None
    assert product["gross_profit"] is None
    assert product["gross_margin_percent"] is None



def test_staff_self_update_cannot_escalate_role_or_admin_flags():
    client, headers = _staff_client()

    with client.application.app_context():
        staff_row = db.session.execute(
            text("SELECT id, is_system FROM users WHERE username = 'permission-staff'")
        ).one()
        staff_id = staff_row.id
        assert staff_row.is_system in (False, 0, '0')

    identity = client.get("/api/v1/auth/me", headers=headers)
    assert identity.status_code == 200
    assert identity.get_json()["id"] == staff_id

    response = client.patch(
        f"/api/v1/users/{staff_id}",
        headers=headers,
        json={
            "operation_id": "staff-self-escalation",
            "role": "admin",
            "is_admin": True,
            "is_primary_admin": True,
            "is_active": False,
        },
    )

    assert response.status_code == 200, response.get_json()
    with client.application.app_context():
        row = db.session.execute(
            text("SELECT role, is_active FROM users WHERE username = 'permission-staff'")
        ).one()
        assert row.role == "staff"
        assert row.is_active in (True, 1)


def test_staff_cannot_edit_another_users_account():
    client, headers = _staff_client()
    with client.application.app_context():
        db.session.execute(text("""
            INSERT INTO users (
                username, password_hash, role, is_active, is_primary_admin, is_system
            )
            VALUES ('permission-other', 'unused', 'staff', TRUE, FALSE, FALSE)
        """))
        db.session.commit()
        other_id = db.session.execute(
            text("SELECT id FROM users WHERE username = 'permission-other'")
        ).scalar_one()

    response = client.patch(
        f"/api/v1/users/{other_id}",
        headers=headers,
        json={"operation_id": "staff-edit-other", "username": "changed-by-staff"},
    )

    assert response.status_code == 403
    with client.application.app_context():
        username = db.session.execute(
            text("SELECT username FROM users WHERE id = :user_id"),
            {"user_id": other_id},
        ).scalar_one()
        assert username == "permission-other"


def test_sensitive_media_and_document_routes_require_bearer_authentication():
    client, _ = _staff_client()
    with client.application.app_context():
        staff_id = db.session.execute(
            text("SELECT id FROM users WHERE username = 'permission-staff'")
        ).scalar_one()
        message = ChatMessage(
            sender_user_id=staff_id,
            content="",
            audio_data=b"test-audio",
            audio_mimetype="audio/wav",
            audio_filename="voice.wav",
        )
        db.session.add(message)
        db.session.commit()
        message_id = message.id

    protected_gets = [
        "/api/v1/products/1/image",
        "/api/v1/chat/messages/1/attachment",
        "/api/v1/sales/1/receipt.pdf",
        "/api/v1/sales/1/invoice.pdf",
        "/api/v1/deliveries/1/label.pdf",
        "/api/v1/users/1/avatar",
        f"/api/v1/chat/messages/{message_id}/audio",
    ]

    for path in protected_gets:
        response = client.get(path)
        assert response.status_code == 401, (
            f"Unauthenticated request unexpectedly reached {path}: "
            f"{response.status_code} {response.get_data(as_text=True)}"
        )

def test_chat_upload_rejects_invalid_payloads_without_persisting_media():
    client, headers = _staff_client()
    invalid_requests = [
        (
            {"content": "", "attachment_base64": "not-base64"},
            "Invalid photo data.",
        ),
        (
            {"content": "", "attachment_base64": "bm90LWEtcGhvdG8="},
            "The uploaded file is not a valid image.",
        ),
        (
            {"content": "", "audio_base64": "bm90LWF1ZGlv", "audio_mimetype": "application/x-executable"},
            "Unsupported voice recording format.",
        ),
        (
            {"content": "", "audio_base64": "not-base64"},
            "Invalid audio data.",
        ),
    ]

    for payload, expected_error in invalid_requests:
        response = client.post("/api/v1/chat/messages", headers=headers, json=payload)
        assert response.status_code == 400
        assert expected_error in response.get_json()["error"]

    with client.application.app_context():
        assert ChatMessage.query.count() == 0


def test_chat_audio_media_token_is_message_bound_and_expires(monkeypatch):
    client, headers = _staff_client()
    with client.application.app_context():
        staff_id = db.session.execute(
            text("SELECT id FROM users WHERE username = 'permission-staff'")
        ).scalar_one()
        message = ChatMessage(
            sender_user_id=staff_id,
            content="",
            audio_data=b"test-audio",
            audio_mimetype="audio/wav",
            audio_filename="voice.wav",
        )
        db.session.add(message)
        db.session.commit()
        message_id = message.id

    token_response = client.get(
        f"/api/v1/chat/messages/{message_id}/audio-token",
        headers=headers,
    )
    assert token_response.status_code == 200
    media_url = token_response.get_json()["url"]
    assert token_response.get_json()["expires_in"] == 300

    from urllib.parse import urlsplit, parse_qs
    token = parse_qs(urlsplit(media_url).query)["media_token"][0]
    from itsdangerous import URLSafeTimedSerializer
    serializer = URLSafeTimedSerializer(
        client.application.secret_key,
        salt="oma-chat-audio",
    )
    wrong_message_token = serializer.dumps({
        "user_id": staff_id,
        "message_id": message_id + 999,
    })
    wrong_message = client.get(
        f"/api/v1/chat/messages/{message_id}/audio?media_token={wrong_message_token}"
    )
    assert wrong_message.status_code == 401

    valid_audio = client.get(media_url)
    assert valid_audio.status_code == 200
    assert valid_audio.data == b"test-audio"
    assert valid_audio.headers["Cache-Control"] == "private, no-store"

    # A signed URL must stop working immediately if its issuing account is disabled.
    with client.application.app_context():
        db.session.execute(
            text("UPDATE users SET is_active = FALSE WHERE id = :user_id"),
            {"user_id": staff_id},
        )
        db.session.commit()
    revoked_audio = client.get(media_url)
    assert revoked_audio.status_code == 401
    assert "no longer valid" in revoked_audio.get_json()["error"].lower()
    with client.application.app_context():
        db.session.execute(
            text("UPDATE users SET is_active = TRUE WHERE id = :user_id"),
            {"user_id": staff_id},
        )
        db.session.commit()

    import itsdangerous.timed
    original_time = itsdangerous.timed.time.time
    monkeypatch.setattr(itsdangerous.timed.time, "time", lambda: original_time() + 301)
    expired_audio = client.get(media_url)
    assert expired_audio.status_code == 401
    assert "expired" in expired_audio.get_json()["error"].lower()

def test_staff_cannot_retrieve_chat_media_created_before_their_account():
    client, headers = _staff_client()
    with client.application.app_context():
        staff_id = db.session.execute(
            text("SELECT id FROM users WHERE username = 'permission-staff'")
        ).scalar_one()
        message = ChatMessage(
            sender_user_id=staff_id,
            content="historical media",
            attachment_data=b"image-bytes",
            attachment_mimetype="image/jpeg",
            attachment_filename="photo.jpg",
            attachment_created_at=datetime.utcnow(),
            audio_data=b"audio-bytes",
            audio_mimetype="audio/wav",
            audio_filename="voice.wav",
            audio_created_at=datetime.utcnow(),
        )
        db.session.add(message)
        db.session.flush()
        message_id = message.id
        db.session.execute(
            text("UPDATE users SET created_at = :created_at WHERE id = :user_id"),
            {"created_at": datetime.utcnow() + timedelta(days=1), "user_id": staff_id},
        )
        db.session.commit()

    photo = client.get(
        f"/api/v1/chat/messages/{message_id}/attachment",
        headers=headers,
    )
    assert photo.status_code == 403

    audio_token = client.get(
        f"/api/v1/chat/messages/{message_id}/audio-token",
        headers=headers,
    )
    assert audio_token.status_code == 403

def test_staff_notification_diagnostics_are_scoped_to_the_authenticated_account():
    client, headers = _staff_client()
    with client.application.app_context():
        staff_id = db.session.execute(
            text("SELECT id FROM users WHERE username = 'permission-staff'")
        ).scalar_one()
        db.session.execute(text("""
            INSERT INTO users (
                username, password_hash, role, is_active, is_primary_admin, is_system
            )
            VALUES ('permission-other-notifications', 'unused', 'staff', TRUE, FALSE, FALSE)
        """))
        db.session.commit()
        other_id = db.session.execute(
            text("SELECT id FROM users WHERE username = 'permission-other-notifications'")
        ).scalar_one()
        db.session.add_all([
            PushDevice(user_id=staff_id, token="staff-device-token", platform="android"),
            PushDevice(user_id=other_id, token="other-device-token", platform="ios"),
            NotificationOutbox(
                event_type="staff-private-error",
                target_user_id=staff_id,
                title="Staff notification",
                body="Staff body",
                status="pending",
                last_error="staff delivery detail",
            ),
            NotificationOutbox(
                event_type="other-private-error",
                target_user_id=other_id,
                title="Other notification",
                body="Other body",
                status="failed",
                last_error="other user's private delivery detail",
            ),
        ])
        db.session.commit()

    response = client.get("/api/v1/notifications/diagnostic", headers=headers)
    assert response.status_code == 200
    data = response.get_json()
    assert [device["platform"] for device in data["devices"]] == ["android"]
    assert data["pending_outbox"] == 1
    assert data["failed_outbox"] == 0
    assert [row["event_type"] for row in data["recent_errors"]] == ["staff-private-error"]
    assert "other user's private delivery detail" not in response.get_data(as_text=True)

def test_staff_cannot_edit_or_delete_another_staff_members_chat_message():
    client, headers = _staff_client()
    with client.application.app_context():
        db.session.execute(text("""
            INSERT INTO users (
                username, password_hash, role, is_active, is_primary_admin, is_system
            )
            VALUES ('permission-chat-owner', 'unused', 'staff', TRUE, FALSE, FALSE)
        """))
        db.session.commit()
        other_id = db.session.execute(
            text("SELECT id FROM users WHERE username = 'permission-chat-owner'")
        ).scalar_one()
        message = ChatMessage(
            sender_user_id=other_id,
            content="Message belonging to another staff member",
        )
        db.session.add(message)
        db.session.commit()
        message_id = message.id

    edit = client.put(
        f"/api/v1/chat/messages/{message_id}",
        headers=headers,
        json={"content": "unauthorized edit"},
    )
    assert edit.status_code == 403

    delete = client.delete(
        f"/api/v1/chat/messages/{message_id}",
        headers=headers,
    )
    assert delete.status_code == 403

    with client.application.app_context():
        stored = db.session.get(ChatMessage, message_id)
        assert stored is not None
        assert stored.content == "Message belonging to another staff member"
        assert stored.deleted_at is None



def test_sync_operation_status_only_recovers_completed_operations_for_authenticated_user():
    client, headers = _staff_client()
    with client.application.app_context():
        staff_id = db.session.execute(
            text("SELECT id FROM users WHERE username = 'permission-staff'")
        ).scalar_one()
        db.session.execute(text("""
            INSERT INTO users (
                username, password_hash, role, is_active, is_primary_admin, is_system
            ) VALUES ('permission-other-owner', 'unused', 'staff', TRUE, FALSE, FALSE)
        """))
        other_id = db.session.execute(
            text("SELECT id FROM users WHERE username = 'permission-other-owner'")
        ).scalar_one()
        db.session.add_all([
            MobileOperation(
                user_id=staff_id, operation_id="staff-op-completed",
                operation_type="create_sale", status="completed",
                response_code=201, response_json={"id": 101},
            ),
            MobileOperation(
                user_id=staff_id, operation_id="staff-op-failed",
                operation_type="create_sale", status="failed",
                response_code=422, response_json={"error": "invalid"},
            ),
            MobileOperation(
                user_id=other_id, operation_id="other-op-completed",
                operation_type="create_sale", status="completed",
                response_code=201, response_json={"id": 202},
            ),
        ])
        db.session.commit()

    response = client.post(
        "/api/v1/sync/operation-status",
        headers=headers,
        json={"operation_ids": [
            "staff-op-completed", "staff-op-failed", "other-op-completed",
        ]},
    )

    assert response.status_code == 200
    assert set(response.get_json()["completed_operation_ids"]) == {
        "staff-op-completed",
    }


def test_sync_operation_status_rejects_invalid_or_oversized_requests():
    client, headers = _staff_client()

    invalid = client.post(
        "/api/v1/sync/operation-status",
        headers=headers,
        json={"operation_ids": ["short"]},
    )
    assert invalid.status_code == 400

    oversized = client.post(
        "/api/v1/sync/operation-status",
        headers=headers,
        json={"operation_ids": [f"operation-{i:03d}" for i in range(101)]},
    )
    assert oversized.status_code == 400


def test_sale_api_rejects_non_finite_prices_and_malformed_scalar_fields():
    client, headers = _staff_client()

    non_finite_price = client.post(
        "/api/v1/sales",
        headers=headers,
        json={
            "operation_id": "sale-nan-price-001",
            "sale_type": "preorder",
            "customer_name": 123,
            "items": [{"qty": 1, "unit_price": "NaN", "product_id": 1}],
        },
    )
    assert non_finite_price.status_code == 400
    assert "selling price" in non_finite_price.get_json()["error"].lower()

    invalid_sale_type = client.post(
        "/api/v1/sales",
        headers=headers,
        json={
            "operation_id": "sale-invalid-type-001",
            "sale_type": 123,
            "customer_name": "Customer",
            "items": [{"qty": 1, "unit_price": "100.00", "product_id": 1}],
        },
    )
    assert invalid_sale_type.status_code == 400


def test_batch_undo_rejects_invalid_idempotency_key_without_internal_error():
    client, headers = _staff_client()
    with client.application.app_context():
        db.session.execute(
            text("UPDATE users SET role = 'admin' WHERE username = 'permission-staff'")
        )
        db.session.commit()

    response = client.post(
        "/api/v1/batches/1/undo-arrival",
        headers=headers,
        json={"operation_id": "x" * 65},
    )
    assert response.status_code == 400
    assert "operation_id" in response.get_json()["error"]


def test_bulk_and_delivery_endpoints_reject_non_integer_ids_without_500():
    client, headers = _staff_client()

    requests = [
        ("POST", "/api/v1/batches/1/sales/bulk", {
            "operation_id": "bulk-invalid-id-001", "add_sale_ids": [None],
        }),
        ("POST", "/api/v1/deliveries", {
            "operation_id": "delivery-invalid-id-01", "sale_ids": [None],
            "method": "Courier",
        }),
        ("POST", "/api/v1/sales/journey", {
            "operation_id": "journey-invalid-id-01", "sale_ids": [None],
            "stage": "packing",
        }),
        ("POST", "/api/v1/shipping", {
            "operation_id": "shipping-invalid-id-01", "sale_id": None,
        }),
    ]
    for method, path, payload in requests:
        response = client.open(path, method=method, json=payload, headers=headers)
        assert response.status_code == 400, (path, response.status_code, response.get_json())
        assert response.is_json

    malformed_delivery_payloads = [
        "12",
        {"operation_id": "delivery-string-ids-01", "sale_ids": "12", "method": "Courier"},
        {"operation_id": "delivery-duplicate-ids", "sale_ids": [1, 1], "method": "Courier"},
        {"operation_id": "delivery-too-many-ids", "sale_ids": list(range(1, 102)), "method": "Courier"},
        {"operation_id": "delivery-bool-id-0001", "sale_ids": [True], "method": "Courier"},
    ]
    for payload in malformed_delivery_payloads:
        response = client.post("/api/v1/deliveries", headers=headers, json=payload)
        assert response.status_code == 400, (payload, response.status_code, response.get_json())
        assert response.is_json


def test_api_write_blueprints_reject_non_object_json_payloads():
    client, headers = _staff_client()
    requests = [
        ("POST", "/api/v1/auth/login", {}, ["not", "an", "object"]),
        ("POST", "/api/v1/notifications/register-device", headers, ["not", "an", "object"]),
        ("POST", "/api/v1/catalog/items", headers, ["not", "an", "object"]),
        ("POST", "/api/v1/catalog/pdfs/preview", headers, ["not", "an", "object"]),
    ]
    for method, path, request_headers, payload in requests:
        response = client.open(
            path, method=method, headers=request_headers, json=payload,
        )
        assert response.status_code == 400, (
            path, response.status_code, response.get_json(),
        )
        assert response.get_json()["error"] == "A JSON object is required."


def test_new_stock_intake_requires_an_explicit_shipping_method():
    client, headers = _staff_client()
    response = client.post(
        "/api/v1/stock-purchases",
        headers=headers,
        json={
            "operation_id": "stock-no-method-001",
            "supplier_name": "Supplier",
            "exchange_rate": 1,
            "items": [{
                "product_id": 1,
                "quantity_ordered": 1,
                "supplier_unit_cost": 100,
            }],
        },
    )
    assert response.status_code == 400
    assert "shipping method" in response.get_json()["error"].lower()


def test_product_api_cannot_overwrite_stock_intake_lot_costs_but_can_change_margin():
    from decimal import Decimal
    from app.models import Product, StockPurchaseItem
    from app.services.stock_costing import (
        create_stock_purchase, receive_stock, mark_stock_sale_ready,
    )

    client, headers = _staff_client()
    with client.application.app_context():
        db.session.execute(
            text("UPDATE users SET role = 'admin' WHERE username = 'permission-staff'")
        )
        user_id = db.session.execute(
            text("SELECT id FROM users WHERE username = 'permission-staff'")
        ).scalar_one()
        product = Product(
            name="Lot-cost protected product", sku="LOT-COST-LOCK",
            cost=100, supplier_cost=100, inbound_shipping_cost=0,
            selling_price=130, stock=0,
            length_cm=10, width_cm=10, height_cm=10, actual_weight_kg=1,
            target_margin_percent=30,
        )
        db.session.add(product)
        db.session.commit()
        product_id = product.id

        purchase = create_stock_purchase({
            "supplier_name": "Supplier", "exchange_rate": 1,
            "items": [{
                "product_id": product_id, "quantity_ordered": 1,
                "supplier_unit_cost": 100, "shipping_method": "sea",
            }],
        }, user_id)
        db.session.commit()
        receipt = receive_stock(purchase, {
            "purchase_item_id": StockPurchaseItem.query.filter_by(purchase_id=purchase.id).one().id,
            "quantity_received": 1,
        }, user_id)
        mark_stock_sale_ready(purchase, receipt.id, {"quantity": 1}, user_id)
        db.session.commit()
        authoritative_cost = Decimal(str(product.cost))
        # Simulate a stale catalogue aggregate from the former product-level
        # calculator. The lot records must restore the authoritative average.
        product.cost = Decimal("9999.00")
        product.supplier_cost = Decimal("8888.00")
        product.inbound_shipping_cost = Decimal("7777.00")
        product.selling_price = Decimal("12000.00")
        db.session.commit()

    rejected = client.patch(
        f"/api/v1/products/{product_id}",
        headers=headers,
        json={
            "operation_id": "product-lot-cost-overwrite",
            "cost": "1",
            "supplier_cost": "1",
            "inbound_shipping_cost": "0",
            "selling_price": "2",
        },
    )
    assert rejected.status_code == 400
    assert "stock-intake lot history" in rejected.get_json()["error"].lower()

    changed_margin = client.patch(
        f"/api/v1/products/{product_id}",
        headers=headers,
        json={
            "operation_id": "product-lot-margin-change",
            "target_margin_percent": "20",
        },
    )
    assert changed_margin.status_code == 200, changed_margin.get_json()
    assert Decimal(str(changed_margin.get_json()["cost"])) == authoritative_cost
    expected_price = (authoritative_cost / Decimal("0.8")).quantize(Decimal("0.01"))
    assert Decimal(str(changed_margin.get_json()["selling_price"])) == expected_price


def test_voiding_overpayment_payment_also_voids_linked_customer_deposit():
    from decimal import Decimal
    from app.models import CustomerAccount, CustomerLedgerEntry, Sale, SalePayment

    app = create_app(TestConfig)
    token = "admin-payment-void-test-token"
    with app.app_context():
        db.create_all()
        db.session.execute(text("""
            INSERT INTO users (
                username, password_hash, api_token, role, is_active,
                is_primary_admin, is_system
            )
            VALUES ('payment-void-admin', 'unused', :token_hash, 'admin', TRUE, TRUE, FALSE)
        """), {"token_hash": hashlib.sha256(token.encode()).hexdigest()})
        admin = db.session.execute(text(
            "SELECT id FROM users WHERE username = 'payment-void-admin'"
        )).scalar_one()
        customer = CustomerAccount(name="Overpayment Customer", normalized_name="overpayment customer")
        db.session.add(customer)
        db.session.flush()
        sale = Sale(
            order_id="OMB-VOID01", customer_name=customer.name, customer=customer,
            sale_type="preorder", subtotal_amount=Decimal("1000.00"),
            total_amount=Decimal("1000.00"), payment_status="Paid", order_status="New",
        )
        db.session.add(sale)
        db.session.flush()
        payment = SalePayment(
            sale_id=sale.id, amount=Decimal("1200.00"),
            transaction_reference="VOID-OVERPAY-PAYMENT",
            payment_method="bank_transfer", verified_by_user_id=admin,
            created_by_user_id=admin,
        )
        db.session.add(payment)
        db.session.flush()
        deposit = CustomerLedgerEntry(
            customer_id=customer.id, entry_type="deposit", amount=Decimal("200.00"),
            reference=f"SALE-OVERPAY-{sale.id}-{payment.id}",
            payment_method="bank_transfer", notes="Overpayment from sale",
            created_by_user_id=admin,
        )
        db.session.add(deposit)
        db.session.commit()
        sale_id, payment_id, deposit_id = sale.id, payment.id, deposit.id

    client = app.test_client()
    response = client.post(
        f"/api/v1/sales/{sale_id}/payments/{payment_id}/void",
        headers={"Authorization": f"Bearer {token}"},
        json={"reason": "Bank receipt was reversed"},
    )
    assert response.status_code == 200, response.get_json()
    with app.app_context():
        payment = db.session.get(SalePayment, payment_id)
        deposit = db.session.get(CustomerLedgerEntry, deposit_id)
        assert payment.voided_at is not None
        assert deposit.voided_at is not None
        assert deposit.voided_by_user_id == admin
        assert "Bank receipt was reversed" in deposit.void_reason
        customer = db.session.get(CustomerAccount, payment.sale.customer_id)
        assert customer is not None
        assert sum(
            (entry.amount for entry in customer.ledger_entries if entry.voided_at is None),
            Decimal("0"),
        ) == Decimal("0.00")



def test_optional_notification_failure_does_not_rollback_business_audit(monkeypatch):
    from app.models import AuditLog, Product
    from app.services import audit

    app = create_app(TestConfig)
    with app.app_context():
        db.create_all()
        db.session.info["_recording_sync_changes"] = True

        def fail_notification(**_kwargs):
            raise RuntimeError("simulated optional notification failure")

        monkeypatch.setattr(audit, "_change_notification_for_audit", fail_notification)
        product = Product(name="Notification isolation product", sku="NOTIFY-ISOLATION", stock=0)
        db.session.add(product)
        audit.record_audit(
            "product.create", target_type="product",
            target_id="new", details={"name": product.name},
        )
        db.session.commit()

        assert Product.query.filter_by(sku="NOTIFY-ISOLATION").one_or_none() is not None
        assert AuditLog.query.filter_by(action="product.create", target_id="new").one_or_none() is not None
        db.session.remove()
        db.drop_all()

