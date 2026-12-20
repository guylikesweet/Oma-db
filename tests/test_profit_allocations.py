from datetime import date, datetime
from decimal import Decimal
from types import SimpleNamespace

import pytest

from app.services.profit_allocations import (
    ProfitAllocationError, _completion_date, _eligible_profit, _period_dates, _split_profit,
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


def test_preorder_waits_for_shipping_settlement_before_profit_allocation():
    row = sale(sale_type="preorder", shipping_payment_settled=False)
    assert _eligible_profit(row) is None
    row.shipping_payment_settled = True
    assert _eligible_profit(row) == (date(2026, 12, 3), Decimal("300.00"))


def test_cancelled_refunded_and_nonpositive_profit_are_excluded():
    assert _eligible_profit(sale(order_status="Cancelled")) is None
    assert _eligible_profit(sale(payment_status="Refunded")) is None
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
