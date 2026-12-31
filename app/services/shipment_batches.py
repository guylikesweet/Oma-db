"""
Shipment batch logic (simplified).

A batch is an inbound consignment containing many customers' sales,
arriving together. It travels by SEA or AIR (chosen when it is created), and
that decides how each sale's shipping is priced when it arrives:
  sea: (CBM x monthly sea rate)          + (actual kg x packing rate)
  normal air: (actual kg x normal monthly air rate)
  express air: (actual kg x express monthly air rate)
When it arrives, EVERY sale in it gets its actual_shipping_cost calculated
at once, using that month's rate (the month of arrival). Settling a sale's shipping payment afterward is
just a confirmation flag — it doesn't recalculate anything — and it's
what individually unlocks that one sale for delivery, not the whole batch.
"""
from datetime import datetime
from zoneinfo import ZoneInfo
from decimal import Decimal

from app import db
from app.models import ShipmentBatch, Sale, SaleJourneyEvent
from app.services.rates import get_volume_rate, get_rate_per_kg, RateMissingError
from app.services.sales import shipping_cost_for_items, refresh_sale_profit
from app.services.push_notifications import flush_outbox
from app.services.audit import record_audit


class BatchValidationError(Exception):
    pass


def validate_shared_space_discount_percent(value):
    """Validate an optional handler-approved shared-space discount (0% or 10–40%).

    Zero explicitly means that this line receives no shared-space discount. The
    web workspace defaults eligible lines to zero until a handler approves a
    reduction, so the API must accept that safe no-discount state.
    """
    try:
        percent = Decimal(str(value))
    except Exception as exc:
        raise BatchValidationError("Shared-space discount must be 0% or between 10% and 40%.") from exc
    if not percent.is_finite() or (percent != Decimal("0") and not Decimal("10") <= percent <= Decimal("40")):
        raise BatchValidationError("Shared-space discount must be 0% or between 10% and 40%.")
    return percent


def validate_shared_space_usable_space_percent(value):
    """Validate the measured usable interior/packed-space percentage."""
    try:
        percent = Decimal(str(value))
    except Exception as exc:
        raise BatchValidationError("Usable-space percentage must be a number from 0% to 100%.") from exc
    if not percent.is_finite() or percent < Decimal("0") or percent > Decimal("100"):
        raise BatchValidationError("Usable-space percentage must be from 0% to 100%.")
    return percent


def validate_shared_space_approval(discount_value, usable_space_value, reason_value, *, item_id=None):
    """Validate one handler's batch-time shared-space decision.

    A zero discount is an explicit no-discount decision and needs no approval
    evidence. Any positive discount requires 10–40%, at least 20% usable packed
    interior space, and a concise reason retained on the sale item.
    """
    percent = validate_shared_space_discount_percent(discount_value)
    usable_percent = validate_shared_space_usable_space_percent(usable_space_value)
    reason = str(reason_value or "").strip()
    prefix = f"Item #{item_id}: " if item_id is not None else ""
    if percent > 0:
        if usable_percent < Decimal("20"):
            raise BatchValidationError(
                prefix + "a shared-space discount requires at least 20% approved usable interior/packed space."
            )
        if len(reason) < 10:
            raise BatchValidationError(prefix + "enter a clear approval reason of at least 10 characters.")
        if len(reason) > 500:
            raise BatchValidationError(prefix + "approval reason must be 500 characters or fewer.")
        return percent, usable_percent, reason
    return percent, None, None


def normalize_mode(value):
    """'air' / 'sea' (any case) -> the stored value; anything else is an error."""
    mode = (value or "").strip().lower()
    if mode in ("normal_air", "air_normal"):
        mode = ShipmentBatch.MODE_AIR
    if mode in ("express", "express_air"):
        mode = ShipmentBatch.MODE_AIR_EXPRESS
    if mode not in ShipmentBatch.MODES:
        raise BatchValidationError("Choose Sea, Normal Air, or Express Air.")
    return mode


def create_batch(
    name, notes=None, transport_mode=ShipmentBatch.MODE_SEA, *,
    sale_ids=None, shared_space_discounts=None, shared_space_usable_space=None,
    shared_space_discount_reasons=None, user=None, commit=True,
):
    """Create a departed batch and lock its complete sale manifest atomically."""
    if not name or not str(name).strip():
        raise BatchValidationError("Batch needs a name.")

    ids = list(dict.fromkeys(int(value) for value in (sale_ids or [])))
    if not ids:
        raise BatchValidationError("Select at least one sale before creating a shipment batch.")

    sales = Sale.query.filter(Sale.id.in_(ids)).with_for_update().all()
    found = {sale.id for sale in sales}
    missing = [sale_id for sale_id in ids if sale_id not in found]
    if missing:
        raise BatchValidationError("Sales not found: " + ", ".join(map(str, missing)) + ".")

    for sale in sales:
        if sale.order_status == "Cancelled":
            raise BatchValidationError(f"Sale #{sale.id} is cancelled and cannot be shipped.")
        if sale.is_stock_sale:
            raise BatchValidationError(f"Sale #{sale.id} is a stock sale and cannot be shipped in a batch.")
        if sale.batch_id is not None:
            raise BatchValidationError(f"Sale #{sale.id} already belongs to a shipment batch.")
        if sale.shipping_payment_settled or sale.delivery_id:
            raise BatchValidationError(f"Sale #{sale.id} is already settled or assigned to delivery.")

    now = datetime.utcnow()
    batch = ShipmentBatch(
        name=str(name).strip(), notes=notes,
        status=ShipmentBatch.STATUS_IN_TRANSIT,
        transport_mode=normalize_mode(transport_mode),
        created_at=now, departed_at=now,
    )
    db.session.add(batch)
    db.session.flush()

    discount_map = {str(key): value for key, value in (shared_space_discounts or {}).items()}
    usable_space_map = {str(key): value for key, value in (shared_space_usable_space or {}).items()}
    reason_map = {str(key): value for key, value in (shared_space_discount_reasons or {}).items()}
    eligible_items = {str(item.id): item for sale in sales for item in sale.items if item.shared_space_eligible}
    for item_id in eligible_items:
        if item_id not in discount_map or str(discount_map[item_id]).strip() == "":
            raise BatchValidationError("Enter a discount percentage for every eligible product line.")
    approvals = {}
    for item_id, raw_percent in discount_map.items():
        if item_id not in eligible_items:
            continue
        approvals[item_id] = validate_shared_space_approval(
            raw_percent,
            usable_space_map.get(item_id, "0"),
            reason_map.get(item_id),
            item_id=item_id,
        )
    for sale in sales:
        sale.batch_id = batch.id
        sale.batch_assigned_at = now
        for item in sale.items:
            if item.shared_space_eligible:
                percent, usable_percent, reason = approvals[str(item.id)]
                item.shared_space_discount_percent = percent
                item.shared_space_usable_space_percent = usable_percent if percent > 0 else None
                item.shared_space_discount_reason = reason if percent > 0 else None
            else:
                item.shared_space_discount_percent = None
                item.shared_space_usable_space_percent = None
                item.shared_space_discount_reason = None

    record_audit(
        "batch.create",
        target_type="shipment_batch",
        target_id=batch.id,
        details={
            "name": batch.name,
            "transport_mode": batch.transport_mode,
            "sale_ids": ids,
            "sale_count": len(ids),
        },
        user=user,
    )
    if commit:
        db.session.commit()
    return batch


def add_sale_to_batch(batch_id, sale_id):
    """A departed batch manifest is immutable."""
    raise BatchValidationError(
        "Shipment contents are locked when the batch is created. Select all sales before creating the batch."
    )


def remove_sale_from_batch(sale_id):
    """A sale cannot be detached from a departed shipment manifest."""
    raise BatchValidationError(
        "Shipment contents are locked when the batch is created. A departed sale cannot be removed."
    )



def update_batch_sales(batch_id, *, add_sale_ids=None, remove_sale_ids=None, commit=True):
    """Legacy compatibility endpoint: a departed batch manifest is immutable."""
    if add_sale_ids or remove_sale_ids:
        raise BatchValidationError(
            "Shipment contents are locked when the batch is created. Sales cannot be added or removed."
        )
    batch = ShipmentBatch.query.get(batch_id)
    if not batch:
        raise BatchValidationError("Batch not found.")
    return batch


def mark_arrived(batch_id, *, commit=True):
    """
    Marks the batch arrived and, using THIS month's rate (the arrival month),
    calculates actual_shipping_cost + total_amount for every sale in it, all at once.
    """
    batch = ShipmentBatch.query.get(batch_id)
    if not batch:
        raise BatchValidationError("Batch not found.")
    if batch.status != ShipmentBatch.STATUS_IN_TRANSIT:
        raise BatchValidationError(f"Batch must be 'In Transit' to mark arrived (currently '{batch.status}').")
    if not batch.sales:
        raise BatchValidationError("Batch has no sales assigned.")

    # The batch's method decides the volume rate. An air batch can't arrive
    # until this month's air rate has been set — never charged as zero.
    try:
        volume_rate = get_volume_rate(batch.transport_mode, datetime.now(ZoneInfo('Africa/Lagos')).date())
    except RateMissingError as e:
        raise BatchValidationError(str(e))
    packing_rate = get_rate_per_kg()

    from app.services.sales import shipping_cost_components, item_volumetric_kg, item_weight_kg, shared_space_discount_for_line
    for sale in batch.sales:
        original_total = Decimal("0")
        discount_total = Decimal("0")
        final_total = Decimal("0")
        volume_total = Decimal("0")
        weight_total = Decimal("0")
        for item in sale.items:
            true_weight = item_weight_kg(item) or Decimal("0")
            if true_weight <= 0:
                raise BatchValidationError(
                    f"True weight (kg) is required to calculate shipping for {getattr(item, 'product_name_snapshot', None) or 'a product'}."
                )
            if batch.transport_mode == ShipmentBatch.MODE_SEA and (item.line_cbm or Decimal("0")) <= 0:
                raise BatchValidationError(
                    f"Valid CBM is required to calculate Sea shipping for {item.product_name_snapshot or 'a product'}."
                )
            volume_part, weight_part = shipping_cost_components(
                batch.transport_mode, item.line_cbm, item_volumetric_kg(item),
                true_weight, volume_rate, packing_rate
            )
            original = volume_part + weight_part
            discount = shared_space_discount_for_line(item, batch.transport_mode, volume_rate)
            item.shipping_cost_before_discount = original
            item.shipping_discount_amount = discount
            item.actual_shipping_cost = original - discount
            original_total += original
            discount_total += discount
            final_total += item.actual_shipping_cost
            volume_total += volume_part
            weight_total += weight_part
        sale.shipping_cost_before_discount = original_total
        sale.shipping_discount_amount = discount_total
        sale.actual_shipping_volume_cost = volume_total
        sale.actual_shipping_weight_cost = weight_total
        sale.actual_shipping_cost = final_total
        sale.total_amount = (sale.subtotal_amount or Decimal("0")) + sale.actual_shipping_cost
        # Recalculate net profit using the immutable landed-cost snapshots on
        # the sale items and the actual shipping cost locked at arrival.
        # Profit accounting retains the undiscounted freight expense; the discount
        # changes only what this customer is billed, not Oma's carrier cost.
        refresh_sale_profit(sale, original_total)

    batch.arrived_at = datetime.utcnow()
    batch.status = ShipmentBatch.STATUS_ARRIVED
    record_audit(
        'batch.arrive',
        target_type='shipment_batch',
        target_id=batch.id,
        details={'transport_mode': batch.transport_mode, 'sale_count': len(batch.sales), 'name': batch.name},
    )
    # record_audit has already posted Annie's arrival update and queued its
    # air/sea-specific push notification in the same transaction.
    if commit:
        db.session.commit()
        try:
            flush_outbox()
        except Exception:
            # The outbox remains committed and can be delivered on a later flush.
            pass
    return batch


def mark_unarrived(batch_id, user_id=None, *, commit=True):
    """Undo an accidental arrival before any sale has been financially settled."""
    batch = ShipmentBatch.query.get(batch_id)
    if not batch:
        raise BatchValidationError("Batch not found.")
    if batch.status != ShipmentBatch.STATUS_ARRIVED:
        raise BatchValidationError(
            f"Batch must be 'Arrived' to undo arrival (currently '{batch.status}')."
        )
    if any(s.shipping_payment_settled for s in batch.sales):
        raise BatchValidationError(
            "Arrival cannot be undone after shipping payment has been settled for a sale in this batch."
        )
    if any(s.delivery_id for s in batch.sales):
        raise BatchValidationError(
            "Arrival cannot be undone after a sale in this batch has been assigned to a delivery."
        )

    for sale in batch.sales:
        sale.actual_shipping_cost = None
        sale.actual_shipping_volume_cost = None
        sale.actual_shipping_weight_cost = None
        sale.shipping_cost_before_discount = None
        sale.shipping_discount_amount = Decimal("0")
        for item in sale.items:
            item.shipping_cost_before_discount = None
            item.shipping_discount_amount = Decimal("0")
            item.actual_shipping_cost = None
        sale.total_amount = sale.subtotal_amount or Decimal("0")
        sale.shipping_payment_settled = False
        sale.shipping_payment_settled_at = None
        # Return the profit figure to the order-time estimate until the batch
        # arrives again and locks a new actual shipping cost.
        refresh_sale_profit(sale)
        # The automatic arrival milestone must be reversible too. Recording
        # the current batch mode as a fresh journey event makes the downgrade
        # visible immediately on every client.
        db.session.add(
            SaleJourneyEvent(
                sale_id=sale.id,
                stage="cross_border",
                user_id=user_id,
            )
        )

    previous_arrival = batch.arrived_at
    batch.arrived_at = None
    batch.status = ShipmentBatch.STATUS_IN_TRANSIT

    record_audit(
        "batch.undo_arrival",
        target_type="shipment_batch",
        target_id=batch.id,
        details={
            "transport_mode": batch.transport_mode,
            "sale_count": len(batch.sales),
            "previous_arrived_at": previous_arrival.isoformat() if previous_arrival else None,
        },
    )

    if commit:
        db.session.commit()
    return batch


def settle_sale_shipping(sale_id):
    """
    Confirms this ONE sale's shipping payment as received. Does not recalculate
    anything (that already happened for the whole batch at arrival) — it just
    flags the sale as settled, which is what unlocks it for delivery.
    """
    sale = Sale.query.get(sale_id)
    if not sale:
        raise BatchValidationError("Sale not found.")
    if not sale.batch_id or not sale.batch:
        raise BatchValidationError("This sale isn't part of a shipment batch yet.")
    if sale.batch.status != ShipmentBatch.STATUS_ARRIVED:
        raise BatchValidationError(
            f"Batch must be 'Arrived' before shipping can be settled (currently '{sale.batch.status}')."
        )
    if sale.shipping_payment_settled:
        raise BatchValidationError(f"Sale #{sale.id}'s shipping payment is already settled.")

    sale.shipping_payment_settled = True
    sale.shipping_payment_settled_at = datetime.utcnow()
    record_audit(
        'shipping.settle',
        target_type='sale',
        target_id=sale.id,
        details={'shipping_amount': str(sale.actual_shipping_cost or 0)},
    )

    db.session.commit()
    return sale
