"""Period-based profit allocation and two-stage transfer/dispensation ledger."""
import calendar
from datetime import date, datetime
from decimal import Decimal, InvalidOperation, ROUND_HALF_UP
from zoneinfo import ZoneInfo

from sqlalchemy.orm import joinedload, selectinload

from app import db
from app.models import Sale, ProfitAllocationPeriod, ProfitAllocation, ProfitAllocationDisbursement, ProfitAllocationAdjustment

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
    delivery = getattr(sale, "delivery", None)
    if (
        sale.order_status in {"Cancelled", "Returned"}
        or sale.payment_status == "Refunded"
        or (delivery is not None and delivery.status == "Returned")
    ):
        return None
    completed = _completion_date(sale)
    if completed is None or sale.profit is None:
        return None
    # Preorder profit is provisional until the inbound batch has arrived and
    # the actual carrier cost has been locked. Product payment remains the
    # eligibility gate; separate shipping-payment settlement is NOT required.
    # Using the later of full product payment and arrival prevents estimated
    # freight from entering a payout snapshot that can no longer be reconciled.
    if not sale.is_stock_sale:
        batch = getattr(sale, "batch", None)
        arrived_at = getattr(batch, "arrived_at", None) if batch is not None else None
        if getattr(sale, "actual_shipping_cost", None) is None or arrived_at is None:
            return None
        completed = max(completed, _business_date(arrived_at))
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
        "order_id": row.sale.order_id if row.sale else row.sale_order_id,
        "customer_name": row.sale.customer_name if row.sale else row.sale_customer_name,
        "completed_at": row.completed_at.isoformat() if row.completed_at else None,
        "carried_forward": bool(row.completed_at and row.completed_at.date() < row.period.start_date),
        "eligible_profit": float(row.eligible_profit),
        "owner_salary": float(row.owner_salary),
        "business_growth": float(row.business_growth),
        "tax_emergency": float(row.tax_emergency),
        "reversed": bool(row.reversed_at),
        "reversal_reason": row.reversal_reason,
        "bucket_status": {
            bucket: (
                "dispensed" if getattr(row, f"{bucket}_dispensed_at") else
                "sent_to_accounts" if (
                    next((item.status for item in row.period.disbursements if item.bucket == bucket), None) == "sent_to_accounts"
                    and _money(getattr(row, f"{bucket}_disbursed_amount")) > ZERO
                ) else
                "offset" if any(item.bucket == bucket for item in row.period.disbursements)
                and _money(getattr(row, f"{bucket}_disbursed_amount")) <= ZERO else
                "outstanding"
            )
            for bucket in BUCKETS
        },
    }


def _bucket_total(period, bucket):
    # Query persisted rows directly: relationship collections can remain cached
    # after a sale allocation is deleted during this same reconciliation pass.
    allocation_total = db.session.query(
        db.func.coalesce(db.func.sum(getattr(ProfitAllocation, bucket)), 0)
    ).filter(ProfitAllocation.period_id == period.id).scalar()
    adjustment_total = db.session.query(
        db.func.coalesce(db.func.sum(getattr(ProfitAllocationAdjustment, bucket)), 0)
    ).filter(ProfitAllocationAdjustment.period_id == period.id).scalar()
    return _money(allocation_total) + _money(adjustment_total)


def _refresh_period_status(period):
    transfers = list(period.disbursements)
    dispensed_count = sum(1 for row in transfers if row.status == "dispensed")
    if len(transfers) == len(BUCKETS) and dispensed_count == len(BUCKETS):
        status = "dispensed"
    elif dispensed_count:
        status = "partially_dispensed"
    elif transfers:
        status = "sent_to_accounts"
    else:
        status = "outstanding"
    period.status = status
    return status


def period_summary(period):
    rows = list(period.allocations)
    adjustments = list(period.adjustments)
    totals = {
        "eligible_profit": (
            sum((Decimal(str(r.eligible_profit)) for r in rows), ZERO)
            + sum((Decimal(str(a.eligible_profit)) for a in adjustments), ZERO)
        ),
        "owner_salary": _bucket_total(period, "owner_salary"),
        "business_growth": _bucket_total(period, "business_growth"),
        "tax_emergency": _bucket_total(period, "tax_emergency"),
    }
    transfer_rows = {row.bucket: row for row in period.disbursements}
    transfers = {
        bucket: {
            "amount": float(row.amount), "account": row.destination_account,
            "reference": row.transaction_reference, "note": row.note,
            "status": row.status,
            "sent_to_accounts_at": (row.sent_to_accounts_at or row.disbursed_at).isoformat(),
            "sent_to_accounts_by": (
                row.sent_to_accounts_by.username if row.sent_to_accounts_by
                else row.disbursed_by.username if row.disbursed_by else None
            ),
            "dispensed_at": row.dispensed_at.isoformat() if row.dispensed_at else None,
            "dispensed_by": row.dispensed_by.username if row.dispensed_by else None,
            # Backward-compatible aliases for older app builds.
            "disbursed_at": row.disbursed_at.isoformat(),
            "disbursed_by": row.disbursed_by.username if row.disbursed_by else None,
        }
        for bucket, row in transfer_rows.items()
    }
    status = _refresh_period_status(period)
    return {
        "period": period.period_key, "start_date": period.start_date.isoformat(),
        "end_date": period.end_date.isoformat(), "status": status,
        "is_disbursed": status == "dispensed", "totals": {key: float(value) for key, value in totals.items()},
        "outstanding": {key: (0.0 if key in transfers else float(totals[key])) for key in BUCKETS},
        "awaiting_dispense": {
            bucket: float(transfer_rows[bucket].amount)
            if bucket in transfer_rows and transfer_rows[bucket].status == "sent_to_accounts" else 0.0
            for bucket in BUCKETS
        },
        "allocations": [_allocation_json(row) for row in rows],
        "adjustments": [{
            "order_id": item.sale_order_id, "customer_name": item.customer_name,
            "reason": item.reason, "eligible_profit": float(item.eligible_profit),
            "owner_salary": float(item.owner_salary), "business_growth": float(item.business_growth),
            "tax_emergency": float(item.tax_emergency),
        } for item in adjustments],
        "disbursements": transfers,
    }


def _next_open_period(after_period):
    year, month = after_period.start_date.year, after_period.start_date.month
    for _ in range(36):
        month += 1
        if month > 12:
            year, month = year + 1, 1
        key = f"{year:04d}-{month:02d}"
        start, end = _period_dates(key)
        target = ProfitAllocationPeriod.query.filter_by(period_key=key).with_for_update().first()
        if target is None:
            target = ProfitAllocationPeriod(period_key=key, start_date=start, end_date=end, status="outstanding")
            db.session.add(target)
            db.session.flush()
        if not target.disbursements:
            return target
    raise ProfitAllocationError("Could not find an open period for the reversal adjustment.")


def reverse_sale_allocation(sale, reason):
    """Remove unpaid shares and roll back any bucket already transferred."""
    row = ProfitAllocation.query.filter_by(sale_id=sale.id).with_for_update().first()
    if row is None or row.reversed_at:
        return False
    row.sale_order_id = row.sale_order_id or sale.order_id
    row.sale_customer_name = row.sale_customer_name or sale.customer_name
    row.reversal_reason = reason
    row.reversed_at = datetime.utcnow()

    sent = {item.bucket for item in row.period.disbursements}
    unsent = set(BUCKETS) - sent
    if not sent:
        db.session.delete(row)
        return True

    # A sent bucket is reversed in the next open period. This restores both
    # cash already paid and any earlier negative balance that this sale had
    # offset. Buckets not yet transferred are removed from this period now.
    if unsent:
        db.session.add(ProfitAllocationAdjustment(
            period_id=row.period_id,
            source_key=f"sale-reversal-unsent:{row.id}",
            sale_order_id=row.sale_order_id,
            customer_name=row.sale_customer_name,
            reason=reason,
            eligible_profit=-sum((_money(getattr(row, bucket)) for bucket in unsent), ZERO),
            owner_salary=-_money(row.owner_salary) if "owner_salary" in unsent else ZERO,
            business_growth=-_money(row.business_growth) if "business_growth" in unsent else ZERO,
            tax_emergency=-_money(row.tax_emergency) if "tax_emergency" in unsent else ZERO,
        ))

    target = _next_open_period(row.period)
    db.session.add(ProfitAllocationAdjustment(
        period_id=target.id,
        source_key=f"sale-reversal-sent:{row.id}",
        sale_order_id=row.sale_order_id,
        customer_name=row.sale_customer_name,
        reason=reason,
        eligible_profit=-sum((_money(getattr(row, bucket)) for bucket in sent), ZERO),
        owner_salary=-_money(row.owner_salary) if "owner_salary" in sent else ZERO,
        business_growth=-_money(row.business_growth) if "business_growth" in sent else ZERO,
        tax_emergency=-_money(row.tax_emergency) if "tax_emergency" in sent else ZERO,
    ))
    if reason == "deleted":
        row.sale = None
    return True


def prepare_period(period_key):
    """Reconcile outstanding allocations and carry negative reversal balances forward."""
    start, end = _period_dates(period_key)
    period = ProfitAllocationPeriod.query.filter_by(period_key=period_key).with_for_update().first()
    if period is None:
        period = ProfitAllocationPeriod(period_key=period_key, start_date=start, end_date=end, status="outstanding")
        db.session.add(period)
        db.session.flush()
    if period.disbursements:
        return period

    sales = (
        Sale.query.options(selectinload(Sale.items), selectinload(Sale.payments))
        .filter(Sale.sale_date <= end)
        .order_by(Sale.id.asc()).all()
    )
    outstanding_rows = ProfitAllocation.query.options(
        joinedload(ProfitAllocation.period), joinedload(ProfitAllocation.sale).selectinload(Sale.payments)
    ).all()
    for existing in outstanding_rows:
        if existing.reversed_at:
            continue
        current = _eligible_profit(existing.sale) if existing.sale is not None else None
        current_period = current[0].strftime("%Y-%m") if current else None
        if current_period != existing.period.period_key:
            if existing.period.disbursements and existing.sale is not None:
                reverse_sale_allocation(existing.sale, _ineligibility_reason(existing.sale))
            elif not existing.period.disbursements:
                db.session.delete(existing)
    db.session.flush()

    period_rows = {row.sale_id: row for row in ProfitAllocation.query.filter_by(period_id=period.id).all()}
    elsewhere = {
        row.sale_id for row in ProfitAllocation.query.filter(
            ProfitAllocation.period_id != period.id, ProfitAllocation.reversed_at.is_(None),
            ProfitAllocation.sale_id.isnot(None),
        ).all()
    }
    eligible_ids = set()
    for sale in sales:
        eligible = _eligible_profit(sale)
        if eligible is None:
            continue
        completed, profit = eligible
        if completed > end or sale.id in elsewhere:
            continue
        if completed < start:
            prior_period = ProfitAllocationPeriod.query.filter_by(period_key=completed.strftime("%Y-%m")).first()
            if prior_period is None or not prior_period.disbursements:
                continue
        eligible_ids.add(sale.id)
        owner, growth, tax = _split_profit(profit)
        row = period_rows.get(sale.id)
        if row is None:
            row = ProfitAllocation(period_id=period.id, sale_id=sale.id)
            db.session.add(row)
        row.sale_order_id = sale.order_id
        row.sale_customer_name = sale.customer_name
        row.completed_at = datetime.combine(completed, datetime.min.time())
        row.eligible_profit = profit
        row.owner_salary = owner
        row.business_growth = growth
        row.tax_emergency = tax
    for sale_id, row in period_rows.items():
        if sale_id not in eligible_ids:
            db.session.delete(row)

    # Carry negative bucket balances forward until later eligible profit offsets them.
    previous_month = start.fromordinal(start.toordinal() - 1)
    previous = ProfitAllocationPeriod.query.filter_by(period_key=previous_month.strftime("%Y-%m")).first()
    if previous is not None:
        negative_buckets = {}
        for bucket in BUCKETS:
            if any(item.bucket == bucket for item in previous.disbursements):
                continue
            deficit = _bucket_total(previous, bucket)
            if deficit < ZERO:
                negative_buckets[bucket] = deficit
        profit_deficit = sum(negative_buckets.values(), ZERO)
        profit_deficit_assigned = False
        for bucket, deficit in negative_buckets.items():
            source = f"carry:{previous.id}:{bucket}"
            exists = ProfitAllocationAdjustment.query.filter_by(source_key=source).first()
            if not exists:
                db.session.add(ProfitAllocationAdjustment(
                    period_id=period.id, source_key=source, sale_order_id=None,
                    customer_name="Prior-period reversal balance", reason="carry_forward",
                    eligible_profit=profit_deficit if not profit_deficit_assigned else ZERO,
                    owner_salary=deficit if bucket == "owner_salary" else ZERO,
                    business_growth=deficit if bucket == "business_growth" else ZERO,
                    tax_emergency=deficit if bucket == "tax_emergency" else ZERO,
                ))
                profit_deficit_assigned = True
    db.session.flush()
    db.session.expire(period, ["allocations", "adjustments"])
    return period


def _ineligibility_reason(sale):
    if sale is None:
        return "deleted"
    if sale.order_status == "Cancelled":
        return "cancelled"
    if sale.payment_status == "Refunded":
        return "refunded"
    delivery = getattr(sale, "delivery", None)
    if delivery is not None and delivery.status == "Returned":
        return "returned"
    return "ineligible"


def confirm_period_bucket_dispensed(period_key, bucket, user):
    """Confirm that a previously sent-to-accounts bucket has actually been dispensed."""
    if bucket not in BUCKETS:
        raise ProfitAllocationError("Choose one valid allocation: owner salary, business growth, or tax/emergency.")
    period = ProfitAllocationPeriod.query.filter_by(period_key=period_key).with_for_update().first()
    if period is None:
        raise ProfitAllocationError("Generate this period's allocations before confirming a disbursement.")
    transfer = ProfitAllocationDisbursement.query.filter_by(
        period_id=period.id, bucket=bucket,
    ).with_for_update().first()
    if transfer is None:
        raise ProfitAllocationError("Record this bucket as sent to accounts before confirming it as dispensed.")
    if transfer.status == "dispensed":
        raise ProfitAllocationError("This allocation has already been confirmed as dispensed.")
    if transfer.status != "sent_to_accounts":
        raise ProfitAllocationError("This allocation is not in a confirmable sent-to-accounts state.")

    now = datetime.utcnow()
    transfer.status = "dispensed"
    transfer.dispensed_at = now
    transfer.dispensed_by_user_id = user.id
    amount_field = bucket + "_disbursed_amount"
    timestamp_field = bucket + "_dispensed_at"
    for allocation in period.allocations:
        if _money(getattr(allocation, amount_field)) > ZERO:
            setattr(allocation, timestamp_field, now)
    period.status = _refresh_period_status(period)
    db.session.flush()
    return period

def record_period_disbursement(period_key, bucket, details, user):
    if bucket not in BUCKETS:
        raise ProfitAllocationError("Choose one valid allocation: owner salary, business growth, or tax/emergency.")
    period = ProfitAllocationPeriod.query.filter_by(period_key=period_key).with_for_update().first()
    if period is None:
        raise ProfitAllocationError("Generate this period's allocations before recording a disbursement.")
    if not period.allocations and not period.adjustments:
        raise ProfitAllocationError("There are no eligible profit allocations to disburse.")
    if any(row.bucket == bucket for row in period.disbursements):
        raise ProfitAllocationError("This allocation has already been sent to accounts. Duplicate transfer is blocked.")
    if not isinstance(details, dict):
        raise ProfitAllocationError("Destination account and transfer reference are required.")
    account = str(details.get("account") or "").strip()
    reference = str(details.get("reference") or "").strip()
    if not account or not reference or len(account) > 160 or len(reference) > 160:
        raise ProfitAllocationError("Enter a valid destination account and transaction reference.")
    if ProfitAllocationDisbursement.query.filter_by(transaction_reference=reference).first():
        raise ProfitAllocationError("This transfer reference has already been recorded.")
    try:
        raw_amount = Decimal(str(details.get("amount")))
        if (
            not raw_amount.is_finite()
            or raw_amount < ZERO
            or raw_amount > Decimal("999999999999.99")
            or raw_amount.quantize(CENT, rounding=ROUND_HALF_UP) != raw_amount
        ):
            raise ValueError
        amount = raw_amount.quantize(CENT, rounding=ROUND_HALF_UP)
    except (InvalidOperation, TypeError, ValueError):
        raise ProfitAllocationError(
            "Enter a finite, non-negative transfer amount with no more than two decimal places."
        ) from None
    expected = _bucket_total(period, bucket)
    if expected <= ZERO:
        raise ProfitAllocationError("There is no positive balance available for this allocation after reversals.")
    if amount != expected:
        raise ProfitAllocationError("The recorded transfer amount must match this allocation's calculated total.")
    note = str(details.get("note") or "").strip()
    if len(note) > 500:
        raise ProfitAllocationError("Disbursement note must be 500 characters or fewer.")
    now = datetime.utcnow()
    transfer = ProfitAllocationDisbursement(
        period_id=period.id, bucket=bucket, amount=amount, destination_account=account,
        transaction_reference=reference, note=note or None, disbursed_at=now,
        disbursed_by_user_id=user.id, status="sent_to_accounts",
        sent_to_accounts_at=now, sent_to_accounts_by_user_id=user.id,
    )
    period.disbursements.append(transfer)

    # Attribute the net transfer to individual sales. Reversal debt is applied
    # oldest-first so a later return reverses only the amount that was truly paid.
    offset = -sum((
        _money(getattr(item, bucket))
        for item in period.adjustments
        if not item.source_key.startswith("sale-reversal-unsent:")
    ), ZERO)
    offset = max(ZERO, offset)
    amount_field = bucket + "_disbursed_amount"
    allocations = sorted(
        (row for row in period.allocations if not row.reversed_at),
        key=lambda row: (row.completed_at, row.id),
    )
    for allocation in allocations:
        original = _money(getattr(allocation, bucket))
        applied_offset = min(original, offset)
        transferred_share = original - applied_offset
        offset -= applied_offset
        setattr(allocation, amount_field, transferred_share)
    period.status = _refresh_period_status(period)
    db.session.flush()
    return period
