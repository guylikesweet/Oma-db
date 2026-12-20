from datetime import date
from decimal import Decimal
from types import SimpleNamespace

from app.services.reports import sales_profit_totals, sales_report


def _sale(**overrides):
    values = {
        "subtotal_amount": Decimal("1000"),
        "total_amount": Decimal("1150"),
        "estimated_shipping_cost": Decimal("150"),
        "actual_shipping_cost": Decimal("100"),
        "is_stock_sale": False,
        "profit": None,
        "items": [
            SimpleNamespace(unit_cost=Decimal("400"), qty=1),
            SimpleNamespace(unit_cost=Decimal("100"), qty=2),
        ],
        "sale_date": date(2026, 12, 10),
    }
    values.update(overrides)
    return SimpleNamespace(**values)


def test_sales_profit_totals_reconcile_cogs_margin_and_actual_shipping():
    result = sales_profit_totals([_sale()])

    assert result == {
        "cogs": Decimal("600"),
        "gross_profit": Decimal("400"),
        "gross_margin_percent": Decimal("40"),
        "net_profit": Decimal("300"),
    }


def test_sales_profit_totals_prefers_saved_canonical_profit():
    result = sales_profit_totals([_sale(profit=Decimal("275"))])

    assert result["net_profit"] == Decimal("275")


def test_sales_report_uses_shared_profit_totals(monkeypatch):
    row = _sale()
    monkeypatch.setattr("app.services.reports.get_sales_in_range", lambda start, end: [row])

    report = sales_report(date(2026, 12, 1), date(2026, 12, 31))

    assert report["totals"]["cogs"] == Decimal("600")
    assert report["totals"]["gross_profit"] == Decimal("400")
    assert report["totals"]["net_profit"] == Decimal("300")
    assert report["start_date"] == date(2026, 12, 1)
    assert report["end_date"] == date(2026, 12, 31)
