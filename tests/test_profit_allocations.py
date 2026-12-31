from datetime import date, datetime
from decimal import Decimal
from types import SimpleNamespace

import pytest

from app.services.profit_allocations import (
    ProfitAllocationError, _business_date, _completion_date, _eligible_profit, _period_dates, _split_profit,
)


def sale(**overrides):
    values = dict(
        id=1, order_status="Delivered", payment_status="Paid", sale_type="stock",
        subtotal_amount=Decimal("1000"), profit=Decimal("300"), sale_date=date(2026, 12, 3),
        shipping_payment_settled=False, payments=[],
    )
    values.update(overrides)
    obj = SimpleNamespace(**values)
    obj.is_stock_sale = obj.sale_type == "stock"
    return obj


def test_business_date_uses_lagos_timezone_for_utc_payment_timestamps():
    # 23:30 UTC is 00:30 the following day in Lagos.
    assert _business_date(datetime(2026, 12, 31, 23, 30)) == date(2027, 1, 1)
    from datetime import timezone
    assert _business_date(datetime(2026, 12, 31, 22, 30, tzinfo=timezone.utc)) == date(2026, 12, 31)


def test_fully_paid_legacy_sale_uses_sale_date_without_payment_ledger():
    assert _completion_date(sale()) == date(2026, 12, 3)


def test_partial_verified_payments_do_not_qualify():
    row = sale(payment_status="Partially Paid", payments=[
        SimpleNamespace(amount=Decimal("400"), voided_at=None, received_at=datetime(2026, 12, 2))
    ])
    assert _completion_date(row) is None


def test_voided_payment_does_not_qualify_even_if_status_is_paid():
    row = sale(payments=[
        SimpleNamespace(amount=Decimal("1000"), voided_at=datetime(2026, 12, 4), received_at=datetime(2026, 12, 1))
    ])
    assert _completion_date(row) is None


def test_completed_ledger_uses_final_verified_payment_date():
    row = sale(payments=[
        SimpleNamespace(amount=Decimal("400"), voided_at=None, received_at=datetime(2026, 12, 1)),
        SimpleNamespace(amount=Decimal("600"), voided_at=None, received_at=datetime(2026, 12, 8)),
    ])
    assert _completion_date(row) == date(2026, 12, 8)


def test_fully_paid_preorder_waits_for_actual_freight_but_not_shipping_payment():
    # Product payment is required, but profit is provisional until arrival locks
    # actual freight. The customer may still owe shipping after this point.
    row = sale(
        sale_type="preorder",
        shipping_payment_settled=False,
        actual_shipping_cost=Decimal("250"),
        batch=SimpleNamespace(arrived_at=datetime(2026, 12, 10, 12, 0)),
    )
    assert _eligible_profit(row) == (date(2026, 12, 10), Decimal("300.00"))


def test_fully_paid_preorder_is_not_allocated_from_estimated_freight():
    row = sale(
        sale_type="preorder",
        shipping_payment_settled=False,
        actual_shipping_cost=None,
        batch=SimpleNamespace(arrived_at=None),
    )
    assert _eligible_profit(row) is None


def test_cancelled_refunded_and_nonpositive_profit_are_excluded():
    assert _eligible_profit(sale(order_status="Cancelled")) is None
    assert _eligible_profit(sale(payment_status="Refunded")) is None
    assert _eligible_profit(sale(delivery=SimpleNamespace(status="Returned"))) is None
    assert _eligible_profit(sale(profit=Decimal("-1"))) is None
    assert _eligible_profit(sale(profit=Decimal("0"))) is None


def test_period_parser_accepts_calendar_month_and_rejects_invalid_values():
    assert _period_dates("2026-12") == (date(2026, 12, 1), date(2026, 12, 31))
    for value in ("2026-13", "26-12", "2026-1", "bad"):
        with pytest.raises(ProfitAllocationError):
            _period_dates(value)


def test_profit_split_uses_50_30_20_and_preserves_every_kobo():
    owner, growth, tax = _split_profit(Decimal("101.01"))
    assert owner == Decimal("50.51")
    assert growth == Decimal("30.30")
    assert tax == Decimal("20.20")
    assert owner + growth + tax == Decimal("101.01")


def test_period_generation_is_idempotent_and_disbursement_is_one_time():
    from app import create_app, db
    from app.models import User, Sale, SalePayment, ProfitAllocation, ShipmentBatch
    from app.services.profit_allocations import prepare_period, record_period_disbursement, confirm_period_bucket_dispensed, period_summary, reverse_sale_allocation

    class TestConfig:
        SECRET_KEY = "profit-test-secret"
        SQLALCHEMY_DATABASE_URI = "sqlite:///:memory:"
        SQLALCHEMY_TRACK_MODIFICATIONS = False
        TESTING = True

    app = create_app(TestConfig)
    with app.app_context():
        db.create_all()
        # The sync-change listener needs a PostgreSQL sequence unavailable in SQLite.
        # This focused accounting-service test intentionally bypasses that unrelated listener.
        db.session.info["_recording_sync_changes"] = True
        admin = User(username="owner", password_hash="test-hash", role="admin", is_primary_admin=True)
        first_batch = ShipmentBatch(
            name="December arrived batch",
            status=ShipmentBatch.STATUS_ARRIVED,
            arrived_at=datetime(2026, 12, 10, 12, 0),
        )
        sale = Sale(
            sale_date=date(2026, 12, 2), customer_name="Ada", order_status="Delivered",
            sale_type="preorder", subtotal_amount=Decimal("1000"), total_amount=Decimal("1200"),
            profit=Decimal("200"), payment_status="Paid", shipping_payment_settled=True,
            actual_shipping_cost=Decimal("200"), batch=first_batch,
        )
        db.session.add_all([admin, first_batch, sale])
        db.session.flush()
        db.session.add(SalePayment(
            sale_id=sale.id, amount=Decimal("1000"), transaction_reference="PROFIT-TEST-1",
            received_at=datetime(2026, 12, 12), verified_at=datetime(2026, 12, 12),
        ))
        db.session.commit()

        period = prepare_period("2026-12")
        db.session.commit()
        summary = period_summary(period)
        assert len(summary["allocations"]) == 1
        assert summary["totals"] == {
            "eligible_profit": 200.0, "owner_salary": 100.0,
            "business_growth": 60.0, "tax_emergency": 40.0,
        }

        # Re-running generation cannot duplicate the sale allocation.
        period = prepare_period("2026-12")
        db.session.commit()
        assert len(period_summary(period)["allocations"]) == 1

        owner_details = {"account": "Owner account", "reference": "TRF-1", "amount": 100, "note": "Owner transfer sent"}
        for invalid_amount in ("NaN", "Infinity", "-Infinity", "100.001", "-1"):
            with pytest.raises(ProfitAllocationError, match="finite"):
                record_period_disbursement(
                    "2026-12", "owner_salary",
                    {"account": "Owner account", "reference": f"INVALID-{invalid_amount}", "amount": invalid_amount},
                    admin,
                )
        period = record_period_disbursement("2026-12", "owner_salary", owner_details, admin)
        db.session.commit()
        sent = period_summary(period)
        assert sent["status"] == "sent_to_accounts"
        assert sent["disbursements"]["owner_salary"]["status"] == "sent_to_accounts"
        assert sent["awaiting_dispense"]["owner_salary"] == 100.0
        assert sent["outstanding"]["business_growth"] == 60.0
        assert sent["outstanding"]["tax_emergency"] == 40.0
        assert sent["allocations"][0]["bucket_status"] == {
            "owner_salary": "sent_to_accounts", "business_growth": "outstanding", "tax_emergency": "outstanding",
        }
        period = confirm_period_bucket_dispensed("2026-12", "owner_salary", admin)
        db.session.commit()
        partial = period_summary(period)
        assert partial["status"] == "partially_dispensed"
        assert partial["disbursements"]["owner_salary"]["status"] == "dispensed"
        assert partial["disbursements"]["owner_salary"]["dispensed_by"] == "owner"
        assert partial["allocations"][0]["bucket_status"] == {
            "owner_salary": "dispensed", "business_growth": "outstanding", "tax_emergency": "outstanding",
        }
        with pytest.raises(ProfitAllocationError, match="already been confirmed as dispensed"):
            confirm_period_bucket_dispensed("2026-12", "owner_salary", admin)
        db.session.rollback()
        # Once any bucket is sent, the remaining balances stay tied to the same snapshot.
        sale.profit = Decimal("999")
        late_batch = ShipmentBatch(
            name="December late batch",
            status=ShipmentBatch.STATUS_ARRIVED,
            arrived_at=datetime(2026, 12, 19, 12, 0),
        )
        late_sale = Sale(
            sale_date=date(2026, 12, 15), customer_name="Grace", order_status="Delivered",
            sale_type="preorder", subtotal_amount=Decimal("500"), total_amount=Decimal("600"),
            profit=Decimal("100"), payment_status="Paid", shipping_payment_settled=True,
            actual_shipping_cost=Decimal("100"), batch=late_batch,
        )
        db.session.add_all([late_batch, late_sale])
        db.session.flush()
        db.session.add(SalePayment(
            sale_id=late_sale.id, amount=Decimal("500"), transaction_reference="PROFIT-TEST-LATE",
            received_at=datetime(2026, 12, 20), verified_at=datetime(2026, 12, 20),
        ))
        db.session.commit()
        next_month = prepare_period("2027-01")
        db.session.commit()
        assert period_summary(period)["totals"]["eligible_profit"] == 200.0
        carried = period_summary(next_month)["allocations"]
        assert len(carried) == 1
        assert carried[0]["customer_name"] == "Grace"
        assert carried[0]["carried_forward"] is True

        with pytest.raises(ProfitAllocationError, match="already been sent to accounts"):
            record_period_disbursement("2026-12", "owner_salary", owner_details, admin)
        db.session.rollback()

        record_period_disbursement("2026-12", "business_growth", {
            "account": "Growth account", "reference": "TRF-2", "amount": 60,
        }, admin)
        db.session.commit()
        confirm_period_bucket_dispensed("2026-12", "business_growth", admin)
        db.session.commit()
        record_period_disbursement("2026-12", "tax_emergency", {
            "account": "Tax reserve", "reference": "TRF-3", "amount": 40,
        }, admin)
        db.session.commit()
        confirm_period_bucket_dispensed("2026-12", "tax_emergency", admin)
        db.session.commit()
        assert period_summary(period)["status"] == "dispensed"
        assert all(value == "dispensed" for value in period_summary(period)["allocations"][0]["bucket_status"].values())
        assert Decimal(str(period.allocations[0].owner_salary_disbursed_amount)) == Decimal("100.00")
        assert Decimal(str(period.allocations[0].business_growth_disbursed_amount)) == Decimal("60.00")
        assert Decimal(str(period.allocations[0].tax_emergency_disbursed_amount)) == Decimal("40.00")
        # A later return preserves the original transfer history and reverses
        # only money already transferred into the next open period.
        assert reverse_sale_allocation(sale, "returned") is True
        sale.order_status = "Returned"
        db.session.commit()
        adjusted = period_summary(next_month)
        assert adjusted["adjustments"][0]["reason"] == "returned"
        assert adjusted["totals"]["owner_salary"] == -50.0
        assert adjusted["totals"]["business_growth"] == -30.0
        assert adjusted["totals"]["tax_emergency"] == -20.0
        assert period_summary(period)["disbursements"]["owner_salary"]["reference"] == "TRF-1"

        late_sale.order_status = "Cancelled"
        following = prepare_period("2027-02")
        db.session.commit()
        assert period_summary(following)["totals"]["eligible_profit"] == -200.0
        assert period_summary(following)["totals"]["owner_salary"] == -100.0
        assert period_summary(following)["totals"]["business_growth"] == -60.0
        assert period_summary(following)["totals"]["tax_emergency"] == -40.0

        # A later month can offset a prior reversal deficit. Per-sale payout
        # attribution ensures a later cancellation reverses the full share,
        # including any prior debt that this sale had temporarily offset.
        offset_sale = Sale(
            sale_date=date(2027, 3, 5), customer_name="Offset customer",
            order_status="Delivered", sale_type="stock",
            subtotal_amount=Decimal("2000"), total_amount=Decimal("2000"),
            profit=Decimal("1000"), payment_status="Paid",
        )
        deletable_sale = Sale(
            sale_date=date(2027, 3, 6), customer_name="Deleted customer",
            order_status="Delivered", sale_type="stock",
            subtotal_amount=Decimal("200"), total_amount=Decimal("200"),
            profit=Decimal("80"), payment_status="Paid",
        )
        db.session.add_all([offset_sale, deletable_sale])
        db.session.commit()
        march = prepare_period("2027-03")
        db.session.commit()
        record_period_disbursement("2027-03", "owner_salary", {
            "account": "Owner account", "reference": "TRF-MARCH-OWNER", "amount": 440,
        }, admin)
        db.session.commit()
        offset_row = ProfitAllocation.query.filter_by(sale_id=offset_sale.id).first()
        deleted_row = ProfitAllocation.query.filter_by(sale_id=deletable_sale.id).first()
        assert Decimal(str(offset_row.owner_salary_disbursed_amount)) == Decimal("400.00")
        assert Decimal(str(deleted_row.owner_salary_disbursed_amount)) == Decimal("40.00")

        assert reverse_sale_allocation(offset_sale, "cancelled") is True
        offset_sale.order_status = "Cancelled"
        assert reverse_sale_allocation(deletable_sale, "deleted") is True
        db.session.delete(deletable_sale)
        db.session.commit()
        historical_deleted = ProfitAllocation.query.filter(
            ProfitAllocation.sale_id.is_(None),
            ProfitAllocation.reversal_reason == "deleted",
        ).first()
        assert historical_deleted is not None
        assert historical_deleted.reversed_at is not None

        april = prepare_period("2027-04")
        db.session.commit()
        april_summary = period_summary(april)
        assert april_summary["totals"]["owner_salary"] == -540.0
        assert april_summary["totals"]["business_growth"] == -60.0
        assert april_summary["totals"]["tax_emergency"] == -40.0


        with pytest.raises(ProfitAllocationError, match="already been sent to accounts"):
            record_period_disbursement("2026-12", "business_growth", {
                "account": "Growth account", "reference": "TRF-2", "amount": 60,
            }, admin)
        db.session.rollback()
        db.drop_all()
