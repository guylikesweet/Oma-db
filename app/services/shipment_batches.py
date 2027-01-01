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
from app.models import (ShipmentBatch, Sale, SaleJourneyEvent, StockPurchase, PackingOrderPurchase, PackingOrderSale, PackingOrder, InventoryLot, InventoryLotConsumption, SaleItem, ProfitAllocation, ProfitAllocationAdjustment)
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




def _capture_stock_sale_profits(purchases):
    purchase_ids = [purchase.id for purchase in purchases]
    if not purchase_ids:
        return {}
    consumptions = (
        db.session.query(InventoryLotConsumption)
        .join(InventoryLot, InventoryLot.id == InventoryLotConsumption.inventory_lot_id)
        .filter(InventoryLot.purchase_id.in_(purchase_ids))
        .all()
    )
    sale_item_ids = {row.sale_item_id for row in consumptions}
    if not sale_item_ids:
        return {}
    sale_items = SaleItem.query.filter(SaleItem.id.in_(sale_item_ids)).all()
    return {
        item.sale_id: Decimal(item.sale.profit or 0)
        for item in sale_items if item.sale is not None
    }


def _refresh_batch_stock_costs(purchases, batch_id, direction, old_profit_by_sale):
    """Revalue open lots and their FIFO sale snapshots without rewriting payout history."""
    if not purchases:
        return
    from app.services.stock_costing import _refresh_purchase_costs
    lot_deltas = {}
    for purchase in purchases:
        lots = InventoryLot.query.filter_by(purchase_id=purchase.id).all()
        before = {lot.id: Decimal(lot.unit_cost or 0) for lot in lots}
        _refresh_purchase_costs(purchase)
        for lot in lots:
            after = Decimal(lot.unit_cost or 0)
            delta = (after - before[lot.id]).quantize(Decimal("0.01"))
            if delta:
                lot_deltas[lot.id] = delta

    affected_sale_item_ids = set()
    for lot_id, delta in lot_deltas.items():
        consumptions = InventoryLotConsumption.query.filter_by(inventory_lot_id=lot_id).all()
        for consumption in consumptions:
            consumption.unit_cost_snapshot = max(
                Decimal("0"),
                Decimal(consumption.unit_cost_snapshot or 0) + delta,
            ).quantize(Decimal("0.01"))
            affected_sale_item_ids.add(consumption.sale_item_id)

    affected_sale_ids = set()
    for sale_item in SaleItem.query.filter(SaleItem.id.in_(affected_sale_item_ids)).all() if affected_sale_item_ids else []:
        consumptions = InventoryLotConsumption.query.filter_by(sale_item_id=sale_item.id).all()
        total_quantity = sum(row.quantity for row in consumptions)
        if total_quantity:
            total_cost = sum(
                (Decimal(row.unit_cost_snapshot or 0) * row.quantity for row in consumptions),
                Decimal("0"),
            )
            sale_item.unit_cost = (total_cost / Decimal(total_quantity)).quantize(Decimal("0.01"))
            affected_sale_ids.add(sale_item.sale_id)

    for sale_id in affected_sale_ids:
        sale = Sale.query.get(sale_id)
        if sale is None:
            continue
        previous_profit = old_profit_by_sale.get(sale_id, Decimal(sale.profit or 0))
        refresh_sale_profit(sale)
        delta_profit = (Decimal(sale.profit or 0) - previous_profit).quantize(Decimal("0.01"))
        if delta_profit == 0:
            continue
        allocation = ProfitAllocation.query.filter_by(sale_id=sale.id).with_for_update().first()
        if allocation is None or allocation.reversed_at is not None:
            continue
        from app.services.profit_allocations import _next_open_period, _split_profit
        target_period = allocation.period
        if target_period.disbursements:
            target_period = _next_open_period(target_period)
        owner, growth, tax = _split_profit(delta_profit)
        db.session.add(ProfitAllocationAdjustment(
            period_id=target_period.id,
            source_key=(
                f"batch-cost-{direction}:{batch_id}:"
                f"{datetime.utcnow().strftime('%Y%m%d%H%M%S%f')}:sale:{sale.id}"
            ),
            sale_order_id=sale.order_id,
            customer_name=sale.customer_name,
            reason="cost_adjustment",
            eligible_profit=delta_profit,
            owner_salary=owner,
            business_growth=growth,
            tax_emergency=tax,
        ))

def create_batch(
    name, notes=None, transport_mode=ShipmentBatch.MODE_SEA, *,
    sale_ids=None, purchase_ids=None, packing_order_ids=None, shared_space_discounts=None,
    shared_space_usable_space=None, shared_space_discount_reasons=None,
    user=None, commit=True,
):
    """Create a departed batch and lock its complete sale manifest atomically."""
    if not name or not str(name).strip():
        raise BatchValidationError("Batch needs a name.")

    mode = normalize_mode(transport_mode)
    ids = list(dict.fromkeys(int(value) for value in (sale_ids or [])))
    stock_ids = list(dict.fromkeys(int(value) for value in (purchase_ids or [])))
    order_ids = list(dict.fromkeys(int(value) for value in (packing_order_ids or [])))
    if order_ids:
        orders = (
            PackingOrder.query.filter(PackingOrder.id.in_(order_ids))
            .order_by(PackingOrder.id.asc()).with_for_update().all()
        )
        if len(orders) != len(order_ids):
            raise BatchValidationError("One or more selected packing orders no longer exist.")
        for order in orders:
            if order.status != "packed":
                raise BatchValidationError(
                    f"Packing order {order.reference} must be marked packed before shipment."
                )
            order_purchases = PackingOrderPurchase.query.filter_by(
                packing_order_id=order.id
            ).all()
            order_sales = PackingOrderSale.query.filter_by(
                packing_order_id=order.id
            ).all()
            if len(order_purchases) < 2:
                raise BatchValidationError(
                    f"Packing order {order.reference} has an incomplete stock-intake manifest."
                )
            stock_ids.extend(row.purchase_id for row in order_purchases)
            ids.extend(row.sale_id for row in order_sales)
        stock_ids = list(dict.fromkeys(stock_ids))
        ids = list(dict.fromkeys(ids))
    if not ids and not stock_ids:
        raise BatchValidationError("Select at least one packing order, preorder sale or stock intake.")

    sales = Sale.query.filter(Sale.id.in_(ids)).order_by(Sale.id.asc()).with_for_update().all() if ids else []
    found = {sale.id for sale in sales}
    missing = [sale_id for sale_id in ids if sale_id not in found]
    if missing:
        raise BatchValidationError("Sales not found: " + ", ".join(map(str, missing)) + ".")

    purchases = (
        StockPurchase.query.filter(StockPurchase.id.in_(stock_ids))
        .order_by(StockPurchase.id.asc()).with_for_update().all()
        if stock_ids else []
    )
    found_purchase_ids = {purchase.id for purchase in purchases}
    missing_purchases = [purchase_id for purchase_id in stock_ids if purchase_id not in found_purchase_ids]
    if missing_purchases:
        raise BatchValidationError("Stock intakes not found: " + ", ".join(map(str, missing_purchases)) + ".")
    for purchase in purchases:
        if purchase.status == "cancelled":
            raise BatchValidationError(f"Stock intake {purchase.reference} is cancelled.")
        if purchase.shipment_batch_id is not None:
            raise BatchValidationError(f"Stock intake {purchase.reference} already belongs to a shipment batch.")
        if not purchase.items:
            raise BatchValidationError(f"Stock intake {purchase.reference} has no product lines.")
        for item in purchase.items:
            if not item.batch_freight_pending:
                continue
            expected_intake_mode = {
                ShipmentBatch.MODE_SEA: "sea",
                ShipmentBatch.MODE_AIR: "normal",
                ShipmentBatch.MODE_AIR_EXPRESS: "express",
            }[mode]
            if (item.shipping_method or "sea").strip().lower() != expected_intake_mode:
                raise BatchValidationError(
                    f"Stock intake {purchase.reference}, {item.product_name_snapshot}: "
                    f"its intake shipping method must match this {mode.replace('_', ' ')} batch."
                )
            if mode in ShipmentBatch.AIR_MODES:
                if Decimal(item.shipping_weight_kg or 0) <= 0:
                    raise BatchValidationError(
                        f"Stock intake {purchase.reference}: every pending-freight line needs positive true weight (kg) for air."
                    )
            elif Decimal(item.shipping_cbm or 0) <= 0:
                raise BatchValidationError(
                    f"Stock intake {purchase.reference}: every pending-freight line needs positive CBM for sea."
                )

    # Packing orders are indivisible physical consolidations. All linked stock
    # intakes and preorder sales must be assigned to the same shipment batch.
    selected_purchase_ids = set(stock_ids)
    selected_sale_ids = set(ids)
    for purchase in purchases:
        links = PackingOrderPurchase.query.filter_by(purchase_id=purchase.id).all()
        for link in links:
            order = PackingOrder.query.get(link.packing_order_id)
            if order is None or order.status != "packed":
                raise BatchValidationError(
                    f"Packing order {order.reference if order else ''} must be marked packed before shipment."
                )
            order_purchase_ids = {
                row.purchase_id for row in PackingOrderPurchase.query.filter_by(packing_order_id=order.id).all()
            }
            order_sale_ids = {
                row.sale_id for row in PackingOrderSale.query.filter_by(packing_order_id=order.id).all()
            }
            if not order_purchase_ids.issubset(selected_purchase_ids) or not order_sale_ids.issubset(selected_sale_ids):
                raise BatchValidationError(
                    f"Include every stock intake and preorder sale from packing order {order.reference} in this shipment batch."
                )

    for sale in sales:
        order_links = PackingOrderSale.query.filter_by(sale_id=sale.id).all()
        for link in order_links:
            order = PackingOrder.query.get(link.packing_order_id)
            if order is None or order.status != "packed":
                raise BatchValidationError(
                    f"Packing order {order.reference if order else ''} must be marked packed before shipment."
                )
            order_purchase_ids = {
                row.purchase_id for row in PackingOrderPurchase.query.filter_by(packing_order_id=order.id).all()
            }
            order_sale_ids = {
                row.sale_id for row in PackingOrderSale.query.filter_by(packing_order_id=order.id).all()
            }
            if not order_purchase_ids.issubset(set(stock_ids)) or not order_sale_ids.issubset(set(ids)):
                raise BatchValidationError(
                    f"Include every stock intake and preorder sale from packing order {order.reference} in this shipment batch."
                )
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
        transport_mode=mode,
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
    from app.services.stock_costing import _record_event
    for purchase in purchases:
        purchase.shipment_batch_id = batch.id
        purchase.updated_at = now
        _record_event(
            purchase, "shipment_batch_assigned",
            details=f"Assigned to shipment batch {batch.name}",
            actor_id=getattr(user, "id", None),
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
            "stock_purchase_ids": stock_ids,
            "stock_purchase_count": len(stock_ids),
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
    stock_purchases = list(getattr(batch, "stock_purchases", []) or [])
    if not batch.sales and not stock_purchases:
        raise BatchValidationError("Batch has no sales or stock intakes assigned.")

    arrival_date = datetime.now(ZoneInfo('Africa/Lagos')).date()
    # One mode-specific tariff drives both preorder and stock freight:
    # Sea = NGN/CBM; Normal/Express Air = NGN/true kg.
    # Stock packing expense is paid at intake (Sea only) and is never repeated here.
    has_pending_stock_freight = any(
        item.batch_freight_pending
        for purchase in stock_purchases
        for item in purchase.items
    )
    try:
        freight_rate = (
            get_volume_rate(batch.transport_mode, arrival_date)
            if batch.sales or has_pending_stock_freight
            else Decimal("0")
        )
    except RateMissingError as e:
        raise BatchValidationError(str(e))
    # Preorder Sea shipments retain their separate packing-weight charge.
    # Air and stock-only arrivals do not need this tariff lookup.
    packing_rate = (
        get_rate_per_kg()
        if batch.sales and batch.transport_mode == ShipmentBatch.MODE_SEA
        else Decimal("0")
    )

    old_stock_sale_profits = _capture_stock_sale_profits(stock_purchases)
    changed_stock_purchases = []
    for purchase in stock_purchases:
        pending_items = [item for item in purchase.items if item.batch_freight_pending]
        for item in pending_items:
            if batch.transport_mode in ShipmentBatch.AIR_MODES:
                basis_value = Decimal(item.shipping_weight_kg or 0)
                basis_label = "true weight (kg)"
            else:
                basis_value = Decimal(item.shipping_cbm or 0)
                basis_label = "CBM"
            if basis_value <= 0:
                raise BatchValidationError(
                    f"Stock intake {purchase.reference}: valid {basis_label} is required for every pending-freight line."
                )
            item.batch_freight_rate = freight_rate
            item.batch_freight_cost_total = (basis_value * freight_rate).quantize(Decimal("0.01"))
            item.batch_freight_pending = False
            item.batch_freight_recorded_at = datetime.utcnow()
        if pending_items:
            changed_stock_purchases.append(purchase)
            from app.services.stock_costing import _record_event
            _record_event(
                purchase, "shipment_batch_freight_applied",
                details=(
                    f"Batch {batch.name}: {('true-weight air' if batch.transport_mode in ShipmentBatch.AIR_MODES else 'CBM sea')} freight NGN "
                    f"{sum((Decimal(i.batch_freight_cost_total or 0) for i in pending_items), Decimal('0'))}"
                ),
            )
    _refresh_batch_stock_costs(
        changed_stock_purchases, batch.id, "arrive", old_stock_sale_profits,
    )

    from app.services.sales import shipping_cost_components, item_weight_kg, shared_space_discount_for_line
    for sale in batch.sales:
        # The company-funded share of packing-order expenses attributable to this
        # preorder is recovered through this sale's shipping settlement. It is
        # separate from carrier tariffs and is never subject to shared-space discounts.
        from app.models import PackingOrderSale, PackingOrderExpenseAllocation
        sale_packing_cost = (
            db.session.query(db.func.coalesce(db.func.sum(PackingOrderExpenseAllocation.amount_ngn), 0))
            .join(SaleItem, SaleItem.id == PackingOrderExpenseAllocation.sale_item_id)
            .filter(SaleItem.sale_id == sale.id)
            .scalar()
        )
        sale_packing_cost = Decimal(str(sale_packing_cost or 0)).quantize(Decimal("0.01"))
        sale.actual_packing_cost = sale_packing_cost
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
                batch.transport_mode, item.line_cbm, None,
                true_weight, freight_rate, packing_rate
            )
            original = volume_part + weight_part
            discount = shared_space_discount_for_line(item, batch.transport_mode, freight_rate)
            item.shipping_cost_before_discount = original
            item.shipping_discount_amount = discount
            item.actual_shipping_cost = original - discount
            original_total += original
            discount_total += discount
            final_total += item.actual_shipping_cost
            volume_total += volume_part
            weight_total += weight_part
        sale.shipping_cost_before_discount = original_total + sale_packing_cost
        sale.shipping_discount_amount = discount_total
        sale.actual_shipping_volume_cost = volume_total
        sale.actual_shipping_weight_cost = weight_total
        sale.actual_shipping_cost = final_total + sale_packing_cost
        sale.total_amount = (sale.subtotal_amount or Decimal("0")) + sale.actual_shipping_cost
        # Recalculate net profit using the immutable landed-cost snapshots on
        # the sale items and the actual shipping cost locked at arrival.
        # Profit accounting retains the undiscounted freight expense; the discount
        # changes only what this customer is billed, not Oma's carrier cost.
        refresh_sale_profit(sale, original_total + sale_packing_cost)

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
    stock_purchases = list(getattr(batch, "stock_purchases", []) or [])
    old_stock_sale_profits = _capture_stock_sale_profits(stock_purchases)
    reversed_stock_purchases = []
    for purchase in stock_purchases:
        changed = False
        for item in purchase.items:
            if item.batch_freight_recorded_at is not None:
                item.batch_freight_cost_total = Decimal("0")
                item.batch_freight_rate = Decimal("0")
                item.batch_freight_recorded_at = None
                item.batch_freight_pending = True
                changed = True
        if changed:
            reversed_stock_purchases.append(purchase)
            from app.services.stock_costing import _record_event
            _record_event(
                purchase, "shipment_batch_freight_reversed",
                details=f"Batch {batch.name} arrival reversed; mode-specific stock freight returned to pending.",
            )
    _refresh_batch_stock_costs(
        reversed_stock_purchases, batch.id, "undo", old_stock_sale_profits,
    )

    for sale in batch.sales:
        sale.actual_shipping_cost = None
        sale.actual_shipping_volume_cost = None
        sale.actual_shipping_weight_cost = None
        sale.actual_packing_cost = Decimal("0")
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
