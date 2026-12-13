from types import SimpleNamespace

from app.services.annie import answer_question, build_audit_update, is_annie_mention


import pytest


class AnnieRegressionConfig:
    SECRET_KEY = "annie-regression-test-secret"
    SQLALCHEMY_DATABASE_URI = "sqlite:///:memory:"
    SQLALCHEMY_TRACK_MODIFICATIONS = False
    TESTING = True
    RATELIMIT_ENABLED = False


@pytest.fixture
def annie_app():
    from app import create_app
    return create_app(AnnieRegressionConfig)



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

def test_process_annie_question_duplicate_delivery_posts_only_one_reply(monkeypatch):
    import app.services.annie as annie

    message = SimpleNamespace(
        id=654, sender_user_id=7, content="@Annie how do I check a sale?", deleted_at=None,
    )
    asker = SimpleNamespace(id=7, is_active=True)
    monkeypatch.setattr(annie.db.session, "get", lambda model, key: message if model is annie.ChatMessage else asker)
    sent_events = set()
    replies = []
    def post_once(content, **kwargs):
        event_key = kwargs["event_key"]
        created = event_key not in sent_events
        sent_events.add(event_key)
        replies.append((content, kwargs, created))
        return SimpleNamespace(id=1001), created
    monkeypatch.setattr(annie, "post_annie_message", post_once)
    monkeypatch.setattr(annie, "answer_question", lambda user, question: "A concise test answer.")
    commits = []
    monkeypatch.setattr(annie.db.session, "commit", lambda: commits.append(True))
    monkeypatch.setattr(annie, "_active_staff_ids", lambda: [])

    first = annie.process_annie_question(654, 7)
    commits_after_first_reply = len(commits)
    second = annie.process_annie_question(654, 7)

    assert first.id == second.id == 1001
    assert len(replies) == 2
    assert replies[0][1]["event_key"] == replies[1][1]["event_key"] == "annie-reply-654"
    assert [row[2] for row in replies] == [True, False]
    assert commits_after_first_reply == 2  # durable reply, then best-effort push outbox transaction
    assert len(commits) == commits_after_first_reply  # duplicate mention does not commit a second reply


def test_due_payment_reminder_scheduler_is_idempotent_across_repeated_runs(monkeypatch, annie_app):
    with annie_app.app_context():
        import app.services.annie as annie

        batch = SimpleNamespace(id=92, name="Batch 92")
        class BatchQuery:
            def filter(self, *args, **kwargs): return self
            def order_by(self, *args, **kwargs): return self
            def all(self): return [batch]

        posted_keys = set()
        class ChatQuery:
            event_key = None
            def filter_by(self, **kwargs):
                self.event_key = kwargs["client_operation_id"]
                return self
            def first(self):
                return object() if self.event_key in posted_keys else None

        monkeypatch.setattr(annie.ShipmentBatch, "query", BatchQuery(), raising=False)
        monkeypatch.setattr(annie.ChatMessage, "query", ChatQuery(), raising=False)
        monkeypatch.setattr("app.services.payments.build_batch_payment_reminders", lambda batch, now: [
            {"product_outstanding": "12000", "estimated_shipping": "3000", "piece_count": 2}
        ])
        monkeypatch.setattr(annie, "_active_staff_ids", lambda: [7, 8])
        commits = []
        monkeypatch.setattr(annie.db.session, "commit", lambda: commits.append(True))
        monkeypatch.setattr("app.services.audit._schedule_outbox_flush", lambda: None)

        def post_once(content, **kwargs):
            key = kwargs["event_key"]
            created = key not in posted_keys
            posted_keys.add(key)
            return SimpleNamespace(id=100), created

        monkeypatch.setattr(annie, "post_annie_message", post_once)

        first = annie.process_due_payment_reminders()
        second = annie.process_due_payment_reminders()

        assert first == 1
        assert second == 0
        assert posted_keys == {"annie-reminder-batch-92-35d"}
        assert len(commits) == 1



def test_due_reminder_scheduler_uses_the_exact_shared_35_day_cutoff(monkeypatch, annie_app):
    from datetime import datetime, timedelta
    import app.services.annie as annie

    with annie_app.app_context():
        now = datetime(2026, 12, 13, 12, 0, 0)
        expected_cutoff = now - timedelta(days=35)

        class BatchQuery:
            def filter(self, *criteria):
                assert len(criteria) == 2
                assert criteria[0].right.value == annie.ShipmentBatch.STATUS_IN_TRANSIT
                assert criteria[1].right.value == expected_cutoff
                return self
            def order_by(self, *args, **kwargs):
                return self
            def all(self):
                return [SimpleNamespace(id=93, name="Boundary batch")]

        class ChatQuery:
            def filter_by(self, **kwargs):
                assert kwargs["client_operation_id"] == "annie-reminder-batch-93-35d"
                return self
            def first(self):
                return None

        monkeypatch.setattr(annie.ShipmentBatch, "query", BatchQuery(), raising=False)
        monkeypatch.setattr(annie.ChatMessage, "query", ChatQuery(), raising=False)
        monkeypatch.setattr(
            "app.services.payments.build_batch_payment_reminders",
            lambda batch, now: [{"product_outstanding": "0", "estimated_shipping": "0", "piece_count": 1}],
        )
        monkeypatch.setattr(annie, "_active_staff_ids", lambda: [])
        monkeypatch.setattr(annie, "post_annie_message", lambda *args, **kwargs: (object(), True))
        monkeypatch.setattr(annie.db.session, "commit", lambda: None)
        monkeypatch.setattr("app.services.audit._schedule_outbox_flush", lambda: None)

        assert annie.process_due_payment_reminders(now=now) == 1

def test_annie_ignores_deleted_message_or_inactive_asking_account(monkeypatch):
    import app.services.annie as annie

    message = SimpleNamespace(
        id=778, sender_user_id=7, content="@Annie answer this", deleted_at=None,
    )
    inactive_asker = SimpleNamespace(id=7, is_active=False)
    monkeypatch.setattr(
        annie.db.session, "get",
        lambda model, key: message if model is annie.ChatMessage else inactive_asker,
    )
    monkeypatch.setattr(
        annie, "post_annie_message",
        lambda *args, **kwargs: (_ for _ in ()).throw(AssertionError("must not post")),
    )
    assert annie.process_annie_question(778, 7) is None

    message.deleted_at = object()
    active_asker = SimpleNamespace(id=7, is_active=True)
    monkeypatch.setattr(
        annie.db.session, "get",
        lambda model, key: message if model is annie.ChatMessage else active_asker,
    )
    assert annie.process_annie_question(778, 7) is None


def test_annie_reply_remains_durable_when_push_enqueue_fails(monkeypatch, annie_app):
    with annie_app.app_context():
        import app.services.annie as annie
        import app.services.push_notifications as push

        message = SimpleNamespace(
            id=779, sender_user_id=7, content="@Annie what can you do?", deleted_at=None,
        )
        asker = SimpleNamespace(id=7, is_active=True)
        monkeypatch.setattr(
            annie.db.session, "get",
            lambda model, key: message if model is annie.ChatMessage else asker,
        )
        reply = SimpleNamespace(id=1002, content="Annie's durable answer")
        monkeypatch.setattr(annie, "post_annie_message", lambda *args, **kwargs: (reply, True))
        monkeypatch.setattr(annie, "_active_staff_ids", lambda: [8])
        monkeypatch.setattr(annie.User, "query", SimpleNamespace(filter_by=lambda **kwargs: SimpleNamespace(first=lambda: None)), raising=False)
        monkeypatch.setattr(annie.PushDevice, "query", SimpleNamespace(filter_by=lambda **kwargs: SimpleNamespace(first=lambda: object())), raising=False)
        commits = []
        rollbacks = []
        monkeypatch.setattr(annie.db.session, "commit", lambda: commits.append(True))
        monkeypatch.setattr(annie.db.session, "rollback", lambda: rollbacks.append(True))
        monkeypatch.setattr(push, "queue_user_notification", lambda *args, **kwargs: (_ for _ in ()).throw(RuntimeError("outbox unavailable")))

        result = annie.process_annie_question(779, 7)

        assert result is reply
        assert len(commits) == 1
        assert len(rollbacks) == 1


def test_queued_annie_reply_is_processed_once_even_when_worker_runs_again(monkeypatch, annie_app):
    with annie_app.app_context():
        import app.services.annie as annie

        message = SimpleNamespace(id=880, content="@Annie how do I check a sale?", deleted_at=None)
        asker = SimpleNamespace(id=7, is_active=True)
        task = SimpleNamespace(
            id=880, status="pending", attempts=0, created_at=annie.datetime.utcnow(),
            message=message, asker=asker, processed_at=None, last_error=None,
        )

        class TaskQuery:
            def filter(self, *args, **kwargs): return self
            def update(self, *args, **kwargs): return 0
            def order_by(self, *args, **kwargs): return self
            def with_for_update(self, **kwargs): return self
            def first(self): return task if task.status == "pending" else None

        monkeypatch.setattr(annie.AnnieReplyTask, "query", TaskQuery(), raising=False)
        monkeypatch.setattr(annie.db.session, "get", lambda model, key: task)
        monkeypatch.setattr(annie, "answer_question", lambda user, question: "A single queued answer.")
        monkeypatch.setattr(annie, "_active_staff_ids", lambda: [7])
        posted = []
        monkeypatch.setattr(
            annie, "post_annie_message",
            lambda content, **kwargs: (posted.append(kwargs["event_key"]) or SimpleNamespace(id=1003), True),
        )
        monkeypatch.setattr("app.services.audit._schedule_outbox_flush", lambda: None)
        monkeypatch.setattr(annie.db.session, "commit", lambda: None)

        first = annie.process_pending_annie_replies(limit=1)
        second = annie.process_pending_annie_replies(limit=1)

        assert first == 1
        assert second == 0
        assert task.status == "completed"
        assert task.attempts == 1
        assert posted == ["annie-reply-880"]


def test_queued_annie_reply_retries_failures_then_marks_task_failed(monkeypatch, annie_app):
    with annie_app.app_context():
        import app.services.annie as annie

        message = SimpleNamespace(id=881, content="@Annie retry this answer", deleted_at=None)
        asker = SimpleNamespace(id=7, is_active=True)
        task = SimpleNamespace(
            id=881, status="pending", attempts=0, created_at=annie.datetime.utcnow(),
            message=message, asker=asker, processed_at=None, last_error=None,
        )

        class TaskQuery:
            def filter(self, *args, **kwargs): return self
            def update(self, *args, **kwargs): return 0
            def order_by(self, *args, **kwargs): return self
            def with_for_update(self, **kwargs): return self
            def first(self): return task if task.status == "pending" else None

        monkeypatch.setattr(annie.AnnieReplyTask, "query", TaskQuery(), raising=False)
        monkeypatch.setattr(annie.db.session, "get", lambda model, key: task)
        monkeypatch.setattr(annie, "answer_question", lambda user, question: (_ for _ in ()).throw(RuntimeError("answer engine unavailable")))
        monkeypatch.setattr(annie, "_active_staff_ids", lambda: [])
        monkeypatch.setattr(annie.db.session, "commit", lambda: None)
        monkeypatch.setattr(annie.db.session, "rollback", lambda: None)

        for expected_attempt in (1, 2, 3):
            assert annie.process_pending_annie_replies(limit=1) == 0
            assert task.attempts == expected_attempt
            assert task.status == ("failed" if expected_attempt == 3 else "pending")
            assert task.last_error == "answer engine unavailable"
        assert task.processed_at is not None
