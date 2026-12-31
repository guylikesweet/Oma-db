from types import SimpleNamespace

from app.services.annie import answer_question, build_audit_update, is_annie_mention



def test_annie_uses_the_current_day_six_demurrage_policy():
    from app.services.annie import DEMURRAGE_POLICY_GUIDANCE

    assert "5 days" in DEMURRAGE_POLICY_GUIDANCE
    assert "day 6" in DEMURRAGE_POLICY_GUIDANCE
    assert "day 8" not in DEMURRAGE_POLICY_GUIDANCE
    assert "₦150 per piece per day" in DEMURRAGE_POLICY_GUIDANCE


def test_annie_mention_is_case_insensitive_and_requires_a_real_tag():
    assert is_annie_mention("@Annie how many batches are in transit?")
    assert is_annie_mention("Hi @ANNIE, what's our sales total?")
    assert not is_annie_mention("Annie how are you?")
    assert not is_annie_mention("@anniversary update please")


def test_annie_audit_updates_skip_private_account_changes():
    assert build_audit_update("password.change", "user", 4, {}) is None
    assert build_audit_update("username.change", "user", 4, {}) is None
    assert build_audit_update("user.update", "user", 4, {"role_changed": True}) is None


def test_annie_audit_update_describes_batch_creation_without_sensitive_data():
    result = build_audit_update(
        "batch.create", "shipment_batch", 24,
        {"name": "Sea Batch 024", "transport_mode": "sea"},
    )
    assert result["title"] == "Shipment batch created"
    assert "Sea Batch 024" in result["body"]
    assert "SEA" in result["body"]
    assert "cost" not in result["body"].lower()


def test_annie_payment_update_uses_only_payment_and_outstanding_values():
    result = build_audit_update(
        "sale.payment.verified", "sale", 81,
        {"amount": "5000.00", "outstanding": "12000.00"},
    )
    assert "₦5,000.00" in result["body"]
    assert "₦12,000.00" in result["body"]
    assert "unit cost" not in result["body"].lower()


def test_annie_greeting_is_direct_and_does_not_ask_a_question():
    answer = answer_question(SimpleNamespace(is_admin=False), "hello")
    assert answer == "Hello! 😊 I'm Annie, your Oma business assistant."
    assert "?" not in answer


def test_annie_unrelated_question_gets_a_direct_limitation_without_prompting(monkeypatch):
    import app.services.annie as annie

    monkeypatch.setattr(annie, "build_business_context", lambda user, question: {})
    answer = answer_question(SimpleNamespace(is_admin=False), "What is the weather?")
    assert "cannot confirm this topic" in answer
    assert "?" not in answer
    assert "Try:" not in answer


def test_annie_answers_from_database_snapshot_without_provider_or_api_key(monkeypatch):
    import app.services.annie as annie

    monkeypatch.delenv("OPENAI_API_KEY", raising=False)
    monkeypatch.setattr(annie, "build_business_context", lambda user, question: {
        "sales_today": {
            "orders": 3, "product_value_ngn": 150000,
            "verified_product_payments_ngn": 90000,
            "product_balance_ngn": 60000,
        },
        "sales_last_7_days": {},
        "outstanding_product_balance_recent_500_open_orders_ngn": 60000,
        "largest_outstanding_orders_recent_500": [],
        "matching_customer_orders": [],
        "shipment_batches": [],
        "shipment_batch_status_counts": {},
        "product_count": 12,
        "total_stock_pieces": 80,
        "matching_products": [],
        "low_stock_products": [],
        "recent_deliveries": [],
        "app_process_guide": [],
        "staff_role": "staff",
        "data_scope_note": "recent 500",
    })
    answer = answer_question(SimpleNamespace(is_admin=False), "How many sales today?")
    assert "3 order(s)" in answer
    assert "₦150,000.00" in answer
    assert "OPENAI_API_KEY" not in answer


def test_annie_does_not_disclose_profit_to_staff(monkeypatch):
    import app.services.annie as annie

    monkeypatch.setattr(annie, "build_business_context", lambda user, question: {
        "staff_role": "staff",
    })
    answer = answer_question(SimpleNamespace(is_admin=False), "What is our profit?")
    assert "can't share profit" in answer


def test_annie_answers_process_questions_from_oma_guide(monkeypatch):
    import app.services.annie as annie

    monkeypatch.setattr(annie, "build_business_context", lambda user, question: {
        "app_process_guide": [
            "Pay Small Small applies to preorder sales: a customer may pay in full or by instalments.",
            "After the first payment, the plan allows up to two further settlements.",
        ],
    })
    answer = answer_question(SimpleNamespace(is_admin=False), "How does Pay Small Small work?")
    assert "Pay Small Small" in answer
    assert "instalments" in answer


def test_only_the_main_branch_annie_scheduler_workflow_is_trusted():
    from app.services.annie import is_trusted_annie_scheduler_claims

    claims = {
        "repository": "guylikesweet/Oma-db",
        "ref": "refs/heads/main",
        "workflow_ref": "guylikesweet/Oma-db/.github/workflows/annie-scheduler.yml@refs/heads/main",
        "event_name": "schedule",
    }
    assert is_trusted_annie_scheduler_claims(claims)
    assert is_trusted_annie_scheduler_claims({**claims, "event_name": "workflow_dispatch"})
    assert not is_trusted_annie_scheduler_claims({**claims, "repository": "attacker/other"})
    assert not is_trusted_annie_scheduler_claims({**claims, "ref": "refs/heads/feature"})
    assert not is_trusted_annie_scheduler_claims({**claims, "workflow_ref": "other.yml"})
    assert not is_trusted_annie_scheduler_claims({**claims, "event_name": "push"})


def test_annie_supports_yesterday_and_month_to_date_sales(monkeypatch):
    import app.services.annie as annie

    monkeypatch.setattr(annie, "build_business_context", lambda user, question: {
        "sales_yesterday": {"orders": 2, "product_value_ngn": 40000, "verified_product_payments_ngn": 30000, "product_balance_ngn": 10000},
        "sales_month_to_date": {"orders": 18, "product_value_ngn": 800000, "verified_product_payments_ngn": 600000, "product_balance_ngn": 200000},
    })
    yesterday = answer_question(SimpleNamespace(is_admin=False), "How much did we sell yesterday?")
    month = answer_question(SimpleNamespace(is_admin=False), "Give me sales month to date")
    assert "yesterday" in yesterday and "2 order(s)" in yesterday
    assert "this month to date" in month and "18 order(s)" in month


def test_annie_business_context_has_lagos_timezone_support():
    import app.services.annie as annie

    assert annie.timezone.utc is not None
    assert annie.ZoneInfo("Africa/Lagos").key == "Africa/Lagos"


def test_annie_help_explains_scope_and_read_only_capability():
    answer = answer_question(SimpleNamespace(is_admin=False), "What can you do?")
    assert "live Oma records" in answer
    assert "cannot change records" in answer


def test_annie_lists_inventory_preview(monkeypatch):
    import app.services.annie as annie

    monkeypatch.setattr(annie, "build_business_context", lambda user, question: {
        "inventory_preview": [{"name": "Blue Dress", "stock_pieces": 4}],
    })
    answer = answer_question(SimpleNamespace(is_admin=False), "List all products")
    assert "Blue Dress: 4 piece(s)" in answer


def test_annie_distinguishes_calendar_week_and_month_periods(monkeypatch):
    import app.services.annie as annie

    def summary(count):
        return {"orders": count, "product_value_ngn": count * 1000,
                "verified_product_payments_ngn": count * 500,
                "product_balance_ngn": count * 500}

    monkeypatch.setattr(annie, "build_business_context", lambda user, question: {
        "sales_this_week": summary(3),
        "sales_last_week": summary(4),
        "sales_last_month": summary(12),
    })
    this_week = answer_question(SimpleNamespace(is_admin=False), "Sales this week")
    last_week = answer_question(SimpleNamespace(is_admin=False), "Sales last week")
    last_month = answer_question(SimpleNamespace(is_admin=False), "Sales last month")
    assert "this calendar week" in this_week and "3 order(s)" in this_week
    assert "last calendar week" in last_week and "4 order(s)" in last_week
    assert "last calendar month" in last_month and "12 order(s)" in last_month



def test_process_annie_question_posts_a_database_answer_without_reply_queue(monkeypatch):
    import app.services.annie as annie

    message = SimpleNamespace(
        id=321, sender_user_id=7, content="@Annie what can you do for me in Oma?",
        deleted_at=None,
    )
    asker = SimpleNamespace(id=7, is_active=True)
    monkeypatch.setattr(annie.db.session, "get", lambda model, key: message if model is annie.ChatMessage else asker)
    posted = {}
    monkeypatch.setattr(annie, "post_annie_message", lambda content, **kwargs: (
        posted.update(content=content, kwargs=kwargs) or SimpleNamespace(id=999), True
    ))
    commits = []
    monkeypatch.setattr(annie.db.session, "commit", lambda: commits.append(True))
    monkeypatch.setattr(annie, "_active_staff_ids", lambda: [])
    monkeypatch.setattr("app.services.audit._schedule_outbox_flush", lambda: None)

    result = annie.process_annie_question(321, 7)

    assert result.id == 999
    assert "live Oma records" in posted["content"]
    assert posted["kwargs"]["event_key"] == "annie-reply-321"
    assert posted["kwargs"]["recipient_user_ids"] == []
    assert commits


def test_annie_aggregates_sales_and_bounds_customer_detail_results():
    from datetime import datetime, timedelta
    from decimal import Decimal

    from app import create_app, db
    from app.models import Delivery, Product, Sale, SaleItem, SalePayment, ShipmentBatch, User
    from app.services.annie import build_business_context

    class AnnieContextTestConfig:
        SECRET_KEY = "annie-context-test"
        SQLALCHEMY_DATABASE_URI = "sqlite:///:memory:"
        SQLALCHEMY_TRACK_MODIFICATIONS = False
        TESTING = True
        PROPAGATE_EXCEPTIONS = False

    app = create_app(AnnieContextTestConfig)
    with app.app_context():
        db.create_all()
        # This test targets Annie's read/query behaviour, not the mobile
        # change-feed listener (whose BigInteger sequence is PostgreSQL-specific).
        db.session.info["_recording_sync_changes"] = True
        try:
            admin = User(
                username="annie-owner",
                password_hash="test-hash",
                role=User.ROLE_ADMIN,
                is_primary_admin=True,
            )
            product = Product(name="Blue Dress", sku="ANNIE-BLUE-001", stock=50)
            batch = ShipmentBatch(
                name="Annie Test Batch",
                transport_mode=ShipmentBatch.MODE_SEA,
                status=ShipmentBatch.STATUS_IN_TRANSIT,
            )
            delivery = Delivery(method="Courier", status=Delivery.STATUS_PENDING)
            db.session.add_all([admin, product, batch, delivery])
            db.session.flush()

            now = datetime.utcnow()
            for index in range(25):
                sale = Sale(
                    order_id=f"ANNIE-ORDER-{index:03d}",
                    customer_name="Ada Example",
                    order_status="New",
                    sale_type="preorder",
                    subtotal_amount=Decimal("100.00"),
                    profit=Decimal("10.00"),
                    batch_id=batch.id if index == 0 else None,
                    delivery_id=delivery.id if index == 0 else None,
                    created_at=now - timedelta(minutes=index),
                )
                db.session.add(sale)
                db.session.flush()
                db.session.add(SaleItem(
                    sale_id=sale.id,
                    product_id=product.id,
                    qty=2,
                ))
                db.session.add(SalePayment(
                    sale_id=sale.id,
                    amount=Decimal("40.00"),
                    transaction_reference=f"ANNIE-TX-{index:03d}",
                    verified_at=now,
                    voided_at=now if index == 0 else None,
                ))
            db.session.commit()

            context = build_business_context(
                admin,
                "Does Ada Example owe money?",
            )

            assert context["matching_customer_order_count"] == 25
            assert len(context["matching_customer_orders"]) == 20
            # Twenty-four active payments count; one voided payment does not.
            assert context["matching_customer_total_ngn"] == 1540.0
            assert context["sales_last_7_days"]["orders"] == 25
            assert context["sales_last_7_days"]["product_value_ngn"] == 2500.0
            assert context["sales_last_7_days"]["verified_product_payments_ngn"] == 960.0
            assert context["admin_only_financial_summary"]["profit_last_7_days_ngn"] == 250.0
            assert context["shipment_batches"][0]["orders"] == 1
            assert context["shipment_batches"][0]["pieces"] == 2
            assert context["recent_deliveries"][0]["sales_count"] == 1
        finally:
            db.session.info.pop("_recording_sync_changes", None)
            db.session.remove()
            db.drop_all()


def test_annie_does_not_announce_retired_automatic_repricing_events():
    from app.services.annie import build_audit_update
    from app.services.audit import _change_notification_for_audit

    for action in (
        "product.repricing.completed",
        "products.repriced",
        "rate.surge.repricing.completed",
    ):
        assert build_audit_update(action, "product", 12, {"affected_count": 8}) is None
        assert _change_notification_for_audit(
            action=action, target_type="product", target_id=12,
            details={"affected_count": 8}, actor_id=1,
        ) is None


def test_annie_keeps_ordinary_rate_change_updates_without_repricing_claims():
    from app.services.annie import build_audit_update
    from app.services.audit import _change_notification_for_audit

    update = build_audit_update(
        "rate.air.update", "monthly_air_rate", 3,
        {"month": "2026-12-01", "rate_type": "normal"},
    )
    notification = _change_notification_for_audit(
        action="rate.air.update", target_type="monthly_air_rate",
        target_id=3, details={"month": "2026-12-01"}, actor_id=1,
    )

    assert update is not None
    assert update["body"] == "Air shipping rate updated."
    assert notification["event_type"] == "rate_change"
    assert "repric" not in update["body"].lower()
    assert "affected" not in update["body"].lower()
