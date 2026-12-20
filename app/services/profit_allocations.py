"""Period-based profit allocation and one-time disbursement ledger."""
import calendar
from datetime import date, datetime
from decimal import Decimal, ROUND_HALF_UP
from zoneinfo import ZoneInfo

from sqlalchemy.orm import joinedload, selectinload

from app import db
from app.models import Sale, ProfitAllocationPeriod, ProfitAllocation, ProfitAllocationDisbursement

CENT = Decimal("0.01")
ZERO = Decimal("0.00")
BUSINESS_TZ = ZoneInfo("Africa/Lagos")
UTC_TZ = ZoneInfo("UTC")
BUCKETS = ("owner_salary", "business_growth", "tax_emergency")


class ProfitAllocationError(ValueError):
    pass


def _money(value):
    return Decimal(str(value or 0)).quantize(CENT, rounding=ROUND_HALF_UP)


def _split_profit(profit):
    profit = _money(profit)
    owner = _money(profit * Decimal("0.50"))
    growth = _money(profit * Decimal("0.30"))
    tax = profit - owner - growth
    return owner, growth, tax


def _business_date(value):
    """Interpret naive database timestamps as UTC, then use Lagos business date."""
    if value is None:
        return None
    if isinstance(value, date) and not isinstance(value, datetime):
        return value
    timestamp = value
    if timestamp.tzinfo is None:
        timestamp = timestamp.replace(tzinfo=UTC_TZ)
    return timestamp.astimezone(BUSINESS_TZ).date()


def _completion_date(sale):
    active = [p for p in sale.payments if not p.voided_at]
    if sale.payments:
        paid = sum((Decimal(str(p.amount or 0)) for p in active), Decimal("0"))
        if paid < Decimal(str(sale.subtotal_amount or 0)):
            return None
        if not active:
            return None
        return _business_date(max(p.received_at for p in active))
    # Compatibility for historical sales recorded as fully paid before the
    # verified installment ledger existed. New PSS orders always have ledger rows.
    if sale.payment_status == "Paid":
        return sale.sale_date
    return None


def _eligible_profit(sale):
    if sale.order_status == "Cancelled" or sale.payment_status == "Refunded":
        return None
    completed = _completion_date(sale)
    if completed is None or sale.profit is None:
        return None
    profit = _money(sale.profit)
    # Losses and zero-profit orders never create a negative/zero payout.
    if profit <= ZERO:
        return None
    return completed, profit


def _period_dates(period_key):
    try:
        year_text, month_text = period_key.split("-", 1)
        year, month = int(year_text), int(month_text)
        if len(year_text) != 4 or len(month_text) != 2 or not 1 <= month <= 12:
            raise ValueError
        start = date(year, month, 1)
        end = date(year, month, calendar.monthrange(year, month)[1])
        return start, end
    except (ValueError, TypeError):
        raise ProfitAllocationError("Choose a valid period in YYYY-MM format.") from None


def _allocation_json(row):
    return {
        "sale_id": row.sale_id,
        "order_id": row.sale.order_id if row.sale else None,
        "customer_name": row.sale.customer_name if row.sale else None,
        "completed_at": row.completed_at.isoformat() if row.completed_at else None,
        "carried_forward": bool(row.completed_at and row.completed_at.date() < row.period.start_date),
        "eligible_profit": float(row.eligible_profit),
        "owner_salary": float(row.owner_salary),
        "business_growth": float(row.business_growth),
        "tax_emergency": float(row.tax_emergency),
        "bucket_status": {
            "owner_salary": "dispensed" if row.owner_salary_dispensed_at else "outstanding",
            "business_growth": "dispensed" if row.business_growth_dispensed_at else "outstanding",
            "tax_emergency": "dispensed" if row.tax_emergency_dispensed_at else "outstanding",
        },
    }


def period_summary(period):
    rows = list(period.allocations)
    totals = {
        "eligible_profit": sum((Decimal(str(r.eligible_profit)) for r in rows), ZERO),
        "owner_salary": sum((Decimal(str(r.owner_salary)) for r in rows), ZERO),
        "business_growth": sum((Decimal(str(r.business_growth)) for r in rows), ZERO),
        "tax_emergency": sum((Decimal(str(r.tax_emergency)) for r in rows), ZERO),
    }
    transfers = {
        row.bucket: {
            "amount": float(row.amount), "account": row.destination_account,
            "reference": row.transaction_reference, "note": row.note,
            "disbursed_at": row.disbursed_at.isoformat(),
            "disbursed_by": row.disbursed_by.username if row.disbursed_by else None,
        }
        for row in period.disbursements
    }
    count = len(transfers)
    status = "dispensed" if count == len(BUCKETS) else ("partially_dispensed" if count else "outstanding")
    period.status = status
    return {
        "period": period.period_key, "start_date": period.start_date.isoformat(),
        "end_date": period.end_date.isoformat(), "status": status,
        "is_disbursed": status == "dispensed", "totals": {key: float(value) for key, value in totals.items()},
        "outstanding": {key: (0.0 if key in transfers else float(totals[key])) for key in BUCKETS},
        "allocations": [_allocation_json(row) for row in rows], "disbursements": transfers,
    }

def prepare_period(period_key):
    """Reconcile an outstanding month; a sale can be snapshotted only once."""
    start, end = _period_dates(period_key)
    period = ProfitAllocationPeriod.query.filter_by(period_key=period_key).with_for_update().first()
    if period is None:
        period = ProfitAllocationPeriod(period_key=period_key, start_date=start, end_date=end, status="outstanding")
        db.session.add(period)
        db.session.flush()
    if period.disbursements:
        # Once any transfer is sent, freeze this month's allocation snapshot;
        # unsent buckets remain outstanding against the same locked totals.
        return period
    sales = (
        Sale.query.options(selectinload(Sale.items), selectinload(Sale.payments))
        .filter(Sale.sale_date <= end)
        .order_by(Sale.id.asc()).all()
    )
    # Reconcile every outstanding snapshot if a payment is voided or completed in a later month.
    outstanding_rows = ProfitAllocation.query.options(joinedload(ProfitAllocation.period), joinedload(ProfitAllocation.sale).selectinload(Sale.payments)).all()
    for existing in outstanding_rows:
        if existing.period.disbursements:
            continue
        current = _eligible_profit(existing.sale)
        current_period = current[0].strftime("%Y-%m") if current else None
        if current_period != existing.period.period_key:
            db.session.delete(existing)
    db.session.flush()
    period_rows = {row.sale_id: row for row in ProfitAllocation.query.filter_by(period_id=period.id).all()}
    elsewhere = {row.sale_id for row in ProfitAllocation.query.filter(ProfitAllocation.period_id != period.id).all()}
    eligible_ids = set()
    for sale in sales:
        eligible = _eligible_profit(sale)
        if eligible is None:
            continue
        completed, profit = eligible
        if completed > end or sale.id in elsewhere:
            continue
        if completed < start:
            # A sale completed in a month already partly paid out is carried
            # into this open month instead of being silently stranded.
            prior_period = ProfitAllocationPeriod.query.filter_by(period_key=completed.strftime("%Y-%m")).first()
            if prior_period is None or not prior_period.disbursements:
                continue
        eligible_ids.add(sale.id)
        owner, growth, tax = _split_profit(profit)
        row = period_rows.get(sale.id)
        if row is None:
            row = ProfitAllocation(period_id=period.id, sale_id=sale.id)
            db.session.add(row)
        row.completed_at = datetime.combine(completed, datetime.min.time())
        row.eligible_profit = profit
        row.owner_salary = owner
        row.business_growth = growth
        row.tax_emergency = tax
    for sale_id, row in period_rows.items():
        if sale_id not in eligible_ids:
            db.session.delete(row)
    db.session.flush()
    db.session.expire(period, ["allocations"])
    return period

def record_period_disbursement(period_key, bucket, details, user):
    if bucket not in BUCKETS:
        raise ProfitAllocationError("Choose one valid allocation: owner salary, business growth, or tax/emergency.")
    period = ProfitAllocationPeriod.query.filter_by(period_key=period_key).with_for_update().first()
    if period is None:
        raise ProfitAllocationError("Generate this period's allocations before recording a disbursement.")
    if not period.allocations:
        raise ProfitAllocationError("There are no eligible profit allocations to disburse.")
    if any(row.bucket == bucket for row in period.disbursements):
        raise ProfitAllocationError("This allocation has already been dispensed. Duplicate disbursement is blocked.")
    if not isinstance(details, dict):
        raise ProfitAllocationError("Destination account and transfer reference are required.")
    account = str(details.get("account") or "").strip()
    reference = str(details.get("reference") or "").strip()
    if not account or not reference or len(account) > 160 or len(reference) > 160:
        raise ProfitAllocationError("Enter a valid destination account and transaction reference.")
    if ProfitAllocationDisbursement.query.filter_by(transaction_reference=reference).first():
        raise ProfitAllocationError("This transfer reference has already been recorded.")
    try:
        amount = _money(details.get("amount"))
    except Exception:
        raise ProfitAllocationError("Enter the exact amount transferred for this allocation.") from None
    expected = sum((Decimal(str(getattr(row, bucket))) for row in period.allocations), ZERO)
    if amount != expected:
        raise ProfitAllocationError("The recorded transfer amount must match this allocation's calculated total.")
    note = str(details.get("note") or "").strip()
    if len(note) > 500:
        raise ProfitAllocationError("Disbursement note must be 500 characters or fewer.")
    now = datetime.utcnow()
    transfer = ProfitAllocationDisbursement(
        period_id=period.id, bucket=bucket, amount=amount, destination_account=account,
        transaction_reference=reference, note=note or None, disbursed_at=now,
        disbursed_by_user_id=user.id,
    )
    period.disbursements.append(transfer)
    field = bucket + "_dispensed_at"
    for allocation in period.allocations:
        setattr(allocation, field, now)
    count = len(period.disbursements)
    period.status = "dispensed" if count == len(BUCKETS) else "partially_dispensed"
    db.session.flush()
    return period
