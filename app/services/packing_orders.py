"""Stock-intake packing orders and shared expense allocation."""
from datetime import datetime
from decimal import Decimal, InvalidOperation, ROUND_HALF_UP, ROUND_FLOOR
import secrets

from app import db
from app.models import (
    PackingOrder, PackingOrderPurchase, PackingOrderExpense,
    PackingOrderExpenseAllocation, PackingOrderSale, StockPurchase, StockPurchaseExpense,
    StockPurchaseEvent, Sale, SaleItem, InventoryLot, InventoryLotConsumption,
)
from app.services.stock_costing import _refresh_purchase_costs, record_stock_payment

CENT = Decimal("0.01")
ZERO = Decimal("0")


class PackingOrderError(ValueError):
    pass


def _amount(value):
    try:
        amount = Decimal(str(value))
    except (InvalidOperation, TypeError, ValueError):
        raise PackingOrderError("Enter a valid packing expense amount.")
    if not amount.is_finite() or amount <= ZERO or amount > Decimal("999999999999.99"):
        raise PackingOrderError("Packing expense must be greater than zero and within the supported amount.")
    return amount.quantize(CENT, rounding=ROUND_HALF_UP)


def _assert_costs_not_consumed(purchase_ids):
    if not purchase_ids:
        return
    consumed = (
        db.session.query(InventoryLotConsumption.id)
        .join(InventoryLot, InventoryLot.id == InventoryLotConsumption.inventory_lot_id)
        .filter(InventoryLot.purchase_id.in_(purchase_ids))
        .first()
    )
    if consumed:
        raise PackingOrderError(
            "One of these intakes already has FIFO stock consumption. Shared packing costs cannot "
            "be reallocated without changing historical sale costs. Use a controlled inventory-cost correction."
        )


def _purchases(order):
    links = PackingOrderPurchase.query.filter_by(packing_order_id=order.id).order_by(PackingOrderPurchase.id.asc()).all()
    return [link.purchase for link in links]


def _normalise_intake_mode(value):
    mode = str(value or "").strip().lower()
    mode = {"normal_air": "normal", "air": "normal", "express_air": "express"}.get(mode, mode)
    if mode not in {"sea", "normal", "express"}:
        raise PackingOrderError("Every stock-intake line must use Sea, Normal Air or Express Air.")
    return mode


def _purchase_mode(purchase):
    modes = {_normalise_intake_mode(item.shipping_method) for item in purchase.items}
    return next(iter(modes)) if len(modes) == 1 else None


def _order_mode(order):
    modes = {_purchase_mode(purchase) for purchase in _purchases(order)}
    if not modes or None in modes or len(modes) != 1:
        raise PackingOrderError("All stock intakes in a packing order must use the same shipment mode.")
    return next(iter(modes))


def _rebuild_expense_allocations(order, expense):
    purchases = _purchases(order)
    if not purchases:
        raise PackingOrderError("Add stock intakes before recording shared packing expenses.")
    _assert_costs_not_consumed([purchase.id for purchase in purchases])
    mode = _order_mode(order)
    expected_basis = "cbm" if mode == "sea" else "weight"
    if expense.allocation_basis != expected_basis:
        raise PackingOrderError(
            f"{mode.replace('_', ' ').title()} packing-order expenses must be allocated by "
            f"{'CBM' if expected_basis == 'cbm' else 'true weight (kg)'}."
        )

    PackingOrderExpenseAllocation.query.filter_by(expense_id=expense.id).delete(synchronize_session=False)
    StockPurchaseExpense.query.filter_by(packing_order_expense_id=expense.id).delete(synchronize_session=False)
    db.session.flush()

    entries = []
    for purchase in purchases:
        for item in sorted(purchase.items, key=lambda row: row.id):
            basis = Decimal(item.shipping_cbm or 0) if expected_basis == "cbm" else Decimal(item.shipping_weight_kg or 0)
            entries.append(("stock", purchase, item, basis))

    sale_links = PackingOrderSale.query.filter_by(packing_order_id=order.id).order_by(PackingOrderSale.id.asc()).all()
    from app.services.sales import item_weight_kg
    for link in sale_links:
        sale = link.sale
        if sale.order_status == "Cancelled" or sale.shipping_payment_settled or sale.delivery_id is not None or sale.batch_id is not None:
            raise PackingOrderError(
                f"Preorder {sale.order_id} is already shipped, settled or assigned to delivery; its packing allocation is locked."
            )
        for item in sorted(sale.items, key=lambda row: row.id):
            basis = Decimal(item.line_cbm or 0) if expected_basis == "cbm" else Decimal(item_weight_kg(item) or 0)
            entries.append(("sale", sale, item, basis))

    if not entries:
        raise PackingOrderError("The packing order has no measurable contents to allocate.")
    label = "CBM" if expected_basis == "cbm" else "true weight (kg)"
    if any(basis <= ZERO for _, _, _, basis in entries):
        raise PackingOrderError(
            f"Every stock and preorder product line needs a positive {label}; "
            "the expense cannot be allocated until all contents have measurements."
        )
    total_basis = sum((basis for _, _, _, basis in entries), ZERO)
    total_cents = int((Decimal(expense.amount_ngn) * 100).to_integral_value(rounding=ROUND_HALF_UP))
    exact_cents = [Decimal(total_cents) * basis / total_basis for _, _, _, basis in entries]
    cents_by_entry = [
        int(value.to_integral_value(rounding=ROUND_FLOOR))
        for value in exact_cents
    ]
    remainder_cents = total_cents - sum(cents_by_entry)
    # Largest-remainder allocation preserves exact proportionality to the
    # nearest kobo while guaranteeing no negative final line.
    remainder_order = sorted(
        range(len(entries)),
        key=lambda index: exact_cents[index] - Decimal(cents_by_entry[index]),
        reverse=True,
    )
    for index in remainder_order[:remainder_cents]:
        cents_by_entry[index] += 1

    refresh_purchases = {}
    for (kind, owner, item, basis), cents in zip(entries, cents_by_entry):
        allocated = (Decimal(cents) / 100).quantize(CENT)
        db.session.add(PackingOrderExpenseAllocation(
            expense_id=expense.id,
            purchase_item_id=item.id if kind == "stock" else None,
            sale_item_id=item.id if kind == "sale" else None,
            amount_ngn=allocated,
        ))
        if kind == "stock":
            purchase = owner
            refresh_purchases[purchase.id] = purchase
            if allocated > ZERO:
                db.session.add(StockPurchaseExpense(
                    purchase_id=purchase.id, purchase_item_id=item.id,
                    packing_order_expense_id=expense.id, category="packing",
                    description=f"Packing order {order.reference}: {expense.description}",
                    amount_original=allocated, currency="NGN", exchange_rate=Decimal("1"),
                    amount_ngn=allocated, funding_source=expense.funding_source,
                    paid_at=expense.paid_at, created_by_user_id=expense.created_by_user_id,
                ))
                purchase.events.append(StockPurchaseEvent(
                    event_type="shared_packing_cost_allocated", event_at=expense.paid_at,
                    details=f"{order.reference}: {expense.description} • ₦{allocated}",
                    actor_user_id=expense.created_by_user_id,
                ))
    db.session.flush()
    db.session.expire(expense, ["allocations"])
    for purchase in refresh_purchases.values():
        db.session.expire(purchase, ["expenses"])
        _refresh_purchase_costs(purchase)



def force_stock_intake_mode(purchase, target_mode, actor_id, peer_purchase_ids):
    """Correct an outlier only when the other selected intakes establish a clear majority."""
    from app.services.stock_costing import _shipping_snapshot, _refresh_purchase_costs, _record_event
    target_mode = _normalise_intake_mode(target_mode)
    try:
        peer_ids = list(dict.fromkeys(int(value) for value in (peer_purchase_ids or []) if int(value) != purchase.id))
    except (TypeError, ValueError):
        raise PackingOrderError("Select the other stock intakes used to establish the majority mode.")
    peers = StockPurchase.query.filter(StockPurchase.id.in_(peer_ids)).order_by(StockPurchase.id.asc()).all() if peer_ids else []
    if len(peers) < 2 or len(peers) != len(peer_ids):
        raise PackingOrderError("At least two other selected stock intakes are required to establish a majority mode.")
    if any(
        peer.status == "cancelled"
        or peer.shipment_batch_id is not None
        or PackingOrderPurchase.query.filter_by(purchase_id=peer.id).first()
        for peer in peers
    ):
        raise PackingOrderError("Only active, unassigned stock intakes can establish the majority mode.")
    peer_modes = [mode for mode in (_purchase_mode(peer) for peer in peers) if mode is not None]
    if not peer_modes:
        raise PackingOrderError("The other selected intakes do not establish a shipment-mode majority.")
    counts = {}
    for mode in peer_modes:
        counts[mode] = counts.get(mode, 0) + 1
    ranked = sorted(counts.items(), key=lambda row: row[1], reverse=True)
    if len(ranked) > 1 and ranked[0][1] == ranked[1][1]:
        raise PackingOrderError("The other selected intakes do not establish a clear majority shipment mode.")
    if ranked[0][1] * 2 <= len(peers) + 1:
        raise PackingOrderError("The requested mode is not the majority of all selected stock intakes.")
    if ranked[0][0] != target_mode:
        raise PackingOrderError("The requested correction does not match the majority mode of the other selected stock intakes.")
    if _purchase_mode(purchase) == target_mode:
        raise PackingOrderError("This intake already matches the majority shipment mode.")
    if purchase.status == "cancelled" or purchase.shipment_batch_id is not None:
        raise PackingOrderError("Cancelled or shipped stock intakes cannot have their transport mode changed.")
    if not purchase.items:
        raise PackingOrderError("A stock intake without product lines cannot be assigned a shipment mode.")
    if PackingOrderPurchase.query.filter_by(purchase_id=purchase.id).first():
        raise PackingOrderError("Remove this intake from its existing draft packing order before changing its mode.")
    _assert_costs_not_consumed([purchase.id])
    old_modes = {_normalise_intake_mode(item.shipping_method) for item in purchase.items}
    if old_modes == {target_mode}:
        return purchase
    for item in purchase.items:
        quantity = Decimal(item.quantity_ordered)
        payload = {
            "shipping_method": target_mode,
            "quantity_ordered": item.quantity_ordered,
            "shipping_weight_kg": Decimal(item.shipping_weight_kg or 0) / quantity,
            "shipping_cbm": Decimal(item.shipping_cbm or 0) / quantity,
        }
        snapshot = _shipping_snapshot(item.product, payload, purchase.purchase_date)
        for key, value in snapshot.items():
            setattr(item, key, value)
    purchase.updated_at = datetime.utcnow()
    _record_event(
        purchase, "shipping_mode_corrected",
        details=(
            f"Handler explicitly changed shipment mode from "
            f"{', '.join(sorted(old_modes)) or 'unknown'} to {target_mode} "
            f"to match the packing-order majority. Off-platform records should be checked."
        ),
        actor_id=actor_id,
    )
    db.session.flush()
    _refresh_purchase_costs(purchase)
    return purchase


def create_packing_order(data, actor_id):
    name = str(data.get("name") or "").strip()
    if not name or len(name) > 160:
        raise PackingOrderError("Enter a packing-order name (160 characters or fewer).")
    raw_ids = data.get("purchase_ids")
    if not isinstance(raw_ids, list):
        raise PackingOrderError("Select at least two stock intakes.")
    try:
        ids = list(dict.fromkeys(int(value) for value in raw_ids))
    except (TypeError, ValueError):
        raise PackingOrderError("The selected stock intakes are invalid.")
    if len(ids) < 2:
        raise PackingOrderError("A packing order must combine at least two stock intakes.")
    purchases = StockPurchase.query.filter(StockPurchase.id.in_(ids)).order_by(StockPurchase.id.asc()).with_for_update().all()
    if len(purchases) != len(ids):
        raise PackingOrderError("One or more selected stock intakes no longer exist.")
    if any(purchase.status == "cancelled" for purchase in purchases):
        raise PackingOrderError("Cancelled stock intakes cannot be packed.")
    purchase_modes = {purchase.id: _purchase_mode(purchase) for purchase in purchases}
    if None in purchase_modes.values():
        raise PackingOrderError("A stock intake contains more than one shipment mode. Correct its product lines before creating this packing order.")
    mode_counts = {}
    for mode in purchase_modes.values():
        mode_counts[mode] = mode_counts.get(mode, 0) + 1
    majority_mode = max(mode_counts, key=mode_counts.get)
    if len(mode_counts) > 1:
        outliers = [purchase.reference for purchase in purchases if purchase_modes[purchase.id] != majority_mode]
        raise PackingOrderError(
            f"Mixed shipment modes detected. Majority mode: {majority_mode.replace('_', ' ').title()}. "
            f"Outlier intake(s): {', '.join(outliers)}. Check off-platform records and correct or move the outlier before creating the order."
        )
    if any(purchase.shipment_batch_id is not None for purchase in purchases):
        raise PackingOrderError("A stock intake already assigned to a shipment batch cannot be added to a new packing order.")
    if PackingOrderPurchase.query.filter(PackingOrderPurchase.purchase_id.in_(ids)).first():
        raise PackingOrderError("A selected stock intake already belongs to a packing order.")

    raw_sale_ids = data.get("sale_ids") or []
    if not isinstance(raw_sale_ids, list):
        raise PackingOrderError("The selected preorder sales are invalid.")
    try:
        sale_ids = list(dict.fromkeys(int(value) for value in raw_sale_ids))
    except (TypeError, ValueError):
        raise PackingOrderError("The selected preorder sales are invalid.")
    sales = Sale.query.filter(Sale.id.in_(sale_ids)).order_by(Sale.id.asc()).with_for_update().all() if sale_ids else []
    if len(sales) != len(sale_ids):
        raise PackingOrderError("One or more selected preorder sales no longer exist.")
    if any(sale.sale_type != "preorder" for sale in sales):
        raise PackingOrderError("Only preorder sales can be included in a packing order.")
    if any(
        sale.order_status == "Cancelled"
        or sale.batch_id is not None
        or sale.shipping_payment_settled
        or sale.delivery_id is not None
        for sale in sales
    ):
        raise PackingOrderError("Cancelled, shipped, settled or delivery-assigned sales cannot be added to a new packing order.")
    if sale_ids and PackingOrderSale.query.filter(PackingOrderSale.sale_id.in_(sale_ids)).first():
        raise PackingOrderError("A selected preorder sale already belongs to a packing order.")
    order = PackingOrder(
        reference="PKO-" + secrets.token_hex(4).upper(),
        name=name,
        notes=str(data.get("notes") or "").strip() or None,
        created_by_user_id=actor_id,
    )
    db.session.add(order)
    db.session.flush()
    for purchase in purchases:
        db.session.add(PackingOrderPurchase(packing_order_id=order.id, purchase_id=purchase.id))
        purchase.events.append(StockPurchaseEvent(
            event_type="packing_order_created",
            event_at=datetime.utcnow(),
            details=f"Added to packing order {order.reference}",
            actor_user_id=actor_id,
        ))
    for sale in sales:
        db.session.add(PackingOrderSale(packing_order_id=order.id, sale_id=sale.id))
    db.session.flush()
    return order


def add_purchase_to_packing_order(order, purchase_id, actor_id):
    if order.status != "draft":
        raise PackingOrderError("A packed order is locked and cannot be changed.")
    purchase = StockPurchase.query.filter_by(id=purchase_id).with_for_update().first()
    if not purchase or purchase.status == "cancelled":
        raise PackingOrderError("Choose an existing, active stock intake.")
    if purchase.shipment_batch_id is not None:
        raise PackingOrderError("A stock intake already assigned to a shipment batch cannot be added to a packing order.")
    if PackingOrderPurchase.query.filter_by(purchase_id=purchase.id).first():
        raise PackingOrderError("This stock intake already belongs to a packing order.")
    existing_modes = {_purchase_mode(member) for member in _purchases(order)}
    new_mode = _purchase_mode(purchase)
    if new_mode is None or (existing_modes and existing_modes != {new_mode}):
        raise PackingOrderError("This stock intake has a different or mixed shipment mode. Check off-platform records and place it in a separate packing order unless the handler explicitly corrects it to the majority mode.")
    _assert_costs_not_consumed([p.id for p in _purchases(order)] + [purchase.id])
    db.session.add(PackingOrderPurchase(packing_order_id=order.id, purchase_id=purchase.id))
    db.session.flush()
    for expense in order.expenses:
        _rebuild_expense_allocations(order, expense)
    purchase.events.append(StockPurchaseEvent(
        event_type="packing_order_added", event_at=datetime.utcnow(),
        details=f"Added to packing order {order.reference}", actor_user_id=actor_id,
    ))
    order.updated_at = datetime.utcnow()
    return order


def remove_purchase_from_packing_order(order, purchase_id, actor_id):
    if order.status != "draft":
        raise PackingOrderError("A packed order is locked and cannot be changed.")
    link = PackingOrderPurchase.query.filter_by(
        packing_order_id=order.id, purchase_id=purchase_id
    ).first()
    if not link:
        raise PackingOrderError("This stock intake is not part of the selected packing order.")
    _assert_costs_not_consumed([p.id for p in _purchases(order)])
    purchase = link.purchase
    db.session.delete(link)
    db.session.flush()

    remaining = _purchases(order)
    try:
        mode = _order_mode(order)
    except PackingOrderError:
        mode = None

    if mode is None:
        # A legacy mixed-mode draft cannot have a valid proportional allocation
        # until its mode is resolved. Reverse derived stock costs temporarily;
        # mark-packed will rebuild every expense using the final mode.
        affected = list({p.id: p for p in [*remaining, purchase]}.values())
        for expense in order.expenses:
            StockPurchaseExpense.query.filter_by(
                packing_order_expense_id=expense.id
            ).delete(synchronize_session=False)
            PackingOrderExpenseAllocation.query.filter_by(
                expense_id=expense.id
            ).delete(synchronize_session=False)
        db.session.flush()
        for expense in order.expenses:
            db.session.expire(expense, ["allocations"])
        for member in affected:
            db.session.expire(member, ["expenses"])
            _refresh_purchase_costs(member)
    else:
        expected_basis = "cbm" if mode == "sea" else "weight"
        for expense in order.expenses:
            expense.allocation_basis = expected_basis
            _rebuild_expense_allocations(order, expense)
        db.session.expire(purchase, ["expenses"])
        _refresh_purchase_costs(purchase)

    purchase.events.append(StockPurchaseEvent(
        event_type="packing_order_removed", event_at=datetime.utcnow(),
        details=f"Removed from packing order {order.reference}", actor_user_id=actor_id,
    ))
    order.updated_at = datetime.utcnow()
    return order



def record_packing_order_payment(order, data, actor_id):
    """Record one NGN payment and allocate it across every supplier balance in the order."""
    if order.status not in ("draft", "packed"):
        raise PackingOrderError("Payments can only be recorded while the packing order is active.")
    links = (
        PackingOrderPurchase.query.filter_by(packing_order_id=order.id)
        .order_by(PackingOrderPurchase.purchase_id.asc()).all()
    )
    purchases = [link.purchase for link in links]
    if len(purchases) < 2:
        raise PackingOrderError("This packing order has no complete stock-intake payment group.")
    try:
        amount = Decimal(str(data.get("amount_ngn")))
    except (InvalidOperation, TypeError, ValueError):
        raise PackingOrderError("Enter the total payment amount in naira.")
    if not amount.is_finite() or amount <= ZERO:
        raise PackingOrderError("Payment amount must be greater than zero.")
    amount = amount.quantize(CENT, rounding=ROUND_HALF_UP)
    balances = []
    for purchase in purchases:
        invoice = sum(
            (Decimal(item.supplier_unit_cost or 0) * Decimal(purchase.exchange_rate or 1)
             * Decimal(item.quantity_ordered) for item in purchase.items), ZERO
        ).quantize(CENT, rounding=ROUND_HALF_UP)
        paid = sum((Decimal(payment.amount_ngn or 0) for payment in purchase.payments), ZERO)
        balances.append(max(ZERO, invoice - paid).quantize(CENT, rounding=ROUND_HALF_UP))
    total_balance = sum(balances, ZERO).quantize(CENT, rounding=ROUND_HALF_UP)
    if total_balance <= ZERO:
        raise PackingOrderError("All supplier balances in this packing order are already settled.")
    if amount > total_balance:
        raise PackingOrderError(
            f"Payment exceeds the combined outstanding supplier balance of ₦{total_balance:,.2f}."
        )
    exact = [(amount * balance / total_balance) if total_balance else ZERO for balance in balances]
    allocations = [value.quantize(CENT, rounding=ROUND_FLOOR) for value in exact]
    remainder = int((amount - sum(allocations, ZERO)) / CENT)
    order_indices = sorted(
        range(len(exact)),
        key=lambda index: (exact[index] - allocations[index], balances[index], -index),
        reverse=True,
    )
    for index in order_indices[:remainder]:
        allocations[index] += CENT
    paid_at = data.get("paid_at") or datetime.utcnow().isoformat()
    method = str(data.get("payment_method") or "bank_transfer").strip().lower()
    funding = str(data.get("funding_source") or "business").strip().lower()
    reference = str(data.get("transaction_reference") or "").strip() or None
    note = str(data.get("note") or "").strip()
    if len(note) > 500 or (reference and len(reference) > 160):
        raise PackingOrderError("Payment note or transaction reference is too long.")
    records = []
    for purchase, allocated in zip(purchases, allocations):
        if allocated <= ZERO:
            continue
        payment = record_stock_payment(purchase, {
            "amount": str(allocated),
            "currency": "NGN",
            "exchange_rate": "1",
            "funding_source": funding,
            "payment_method": method,
            "transaction_reference": reference,
            "paid_at": paid_at,
            "note": (f"Packing order {order.reference}" + (f" • {note}" if note else ""))[:500],
        }, actor_id)
        records.append({
            "purchase_id": purchase.id,
            "purchase_reference": purchase.reference,
            "supplier_name": purchase.supplier_name,
            "amount_ngn": float(allocated),
            "payment_id": payment.id,
        })
    db.session.flush()
    return {"amount_ngn": float(amount), "allocations": records}

def record_packing_order_expense(order, data, actor_id):
    if order.status != "draft":
        raise PackingOrderError("A packed order is locked; no new costs can be added.")
    amount = _amount(data.get("amount_ngn", data.get("amount")))
    basis = str(data.get("allocation_basis") or "").strip().lower()
    mode = _order_mode(order)
    expected_basis = "cbm" if mode == "sea" else "weight"
    if basis != expected_basis:
        raise PackingOrderError(
            f"This {mode.replace('_', ' ').title()} packing order must allocate shared expenses by "
            f"{'CBM' if expected_basis == 'cbm' else 'true weight (kg)'}."
        )
    description = str(data.get("description") or "Shared packing expense").strip()
    if not description or len(description) > 255:
        raise PackingOrderError("Expense description is required and must be 255 characters or fewer.")
    funding = str(data.get("funding_source") or "business").lower()
    if funding not in {"business", "other"}:
        raise PackingOrderError("Funding source must be business or other.")
    if PackingOrderSale.query.filter_by(packing_order_id=order.id).first() and funding != "business":
        raise PackingOrderError(
            "The company must fund a shared expense when preorder contents are included; "
            "their allocated share is recovered through customer shipping settlement."
        )
    raw_date = data.get("paid_at")
    try:
        paid_at = datetime.fromisoformat(str(raw_date).replace("Z", "+00:00")) if raw_date else datetime.utcnow()
        if paid_at.tzinfo is not None:
            paid_at = paid_at.replace(tzinfo=None)
    except ValueError:
        raise PackingOrderError("Enter a valid expense payment date.")
    expense = PackingOrderExpense(
        packing_order_id=order.id, description=description, amount_ngn=amount,
        allocation_basis=basis, funding_source=funding, paid_at=paid_at,
        created_by_user_id=actor_id,
    )
    db.session.add(expense)
    db.session.flush()
    _rebuild_expense_allocations(order, expense)
    order.updated_at = datetime.utcnow()
    return expense


def mark_packing_order_packed(order, actor_id):
    if order.status != "draft":
        raise PackingOrderError("This packing order is already packed.")
    mode = _order_mode(order)
    if len(order.purchases) < 2:
        raise PackingOrderError("A packing order needs at least two stock intakes.")
    expected_basis = "cbm" if mode == "sea" else "weight"
    for expense in order.expenses:
        # Mode is authoritative: rebuild any draft/legacy allocation against
        # every physical content line before locking the packing order.
        expense.allocation_basis = expected_basis
        _rebuild_expense_allocations(order, expense)
    order.status = "packed"
    order.updated_at = datetime.utcnow()
    for purchase in _purchases(order):
        purchase.events.append(StockPurchaseEvent(
            event_type="packing_order_packed", event_at=datetime.utcnow(),
            details=f"Packing order {order.reference} marked packed", actor_user_id=actor_id,
        ))
    return order


def packing_order_json(order):
    purchases = _purchases(order)
    sale_links = PackingOrderSale.query.filter_by(packing_order_id=order.id).order_by(PackingOrderSale.id.asc()).all()
    expense_rows = PackingOrderExpense.query.filter_by(packing_order_id=order.id).order_by(PackingOrderExpense.id.asc()).all()
    expenses = []
    for expense in expense_rows:
        allocations = []
        for allocation in expense.allocations:
            if allocation.purchase_item_id is not None:
                item = allocation.purchase_item
                allocations.append({
                    "kind": "stock", "purchase_item_id": item.id, "purchase_id": item.purchase_id,
                    "supplier_name": item.purchase.supplier_name,
                    "product_name": item.product_name_snapshot,
                    "amount_ngn": float(allocation.amount_ngn),
                })
            else:
                item = allocation.sale_item
                allocations.append({
                    "kind": "preorder", "sale_item_id": item.id, "sale_id": item.sale_id,
                    "order_id": item.sale.order_id, "customer_name": item.sale.customer_name,
                    "product_name": item.product_name_snapshot,
                    "amount_ngn": float(allocation.amount_ngn),
                })
        expenses.append({
            "id": expense.id, "description": expense.description,
            "amount_ngn": float(expense.amount_ngn),
            "allocation_basis": expense.allocation_basis,
            "funding_source": expense.funding_source,
            "paid_at": expense.paid_at.isoformat(), "allocations": allocations,
        })
    order_modes = {_purchase_mode(purchase) for purchase in purchases}
    transport_mode = (
        next(iter(order_modes))
        if order_modes and None not in order_modes and len(order_modes) == 1
        else "mixed"
    )
    return {
        "id": order.id, "reference": order.reference, "name": order.name,
        "status": order.status, "notes": order.notes, "transport_mode": transport_mode,
        "created_at": order.created_at.isoformat(), "updated_at": order.updated_at.isoformat(),
        "purchases": [{
            "id": purchase.id, "reference": purchase.reference,
            "supplier_name": purchase.supplier_name, "status": purchase.status,
            "shipment_batch_id": purchase.shipment_batch_id,
            "supplier_invoice_ngn": float(sum(
                (Decimal(item.supplier_unit_cost or 0) * Decimal(purchase.exchange_rate or 1)
                 * Decimal(item.quantity_ordered) for item in purchase.items), ZERO
            ).quantize(CENT)),
            "supplier_paid_ngn": float(sum((Decimal(payment.amount_ngn or 0) for payment in purchase.payments), ZERO)),
            "supplier_balance_ngn": float(max(
                ZERO,
                sum((Decimal(item.supplier_unit_cost or 0) * Decimal(purchase.exchange_rate or 1)
                     * Decimal(item.quantity_ordered) for item in purchase.items), ZERO)
                - sum((Decimal(payment.amount_ngn or 0) for payment in purchase.payments), ZERO)
            ).quantize(CENT)),
            "payments": [{
                "id": payment.id, "amount_ngn": float(payment.amount_ngn),
                "currency": payment.currency, "funding_source": payment.funding_source,
                "payment_method": payment.payment_method,
                "transaction_reference": payment.transaction_reference,
                "paid_at": payment.paid_at.isoformat(),
                "note": payment.note,
            } for payment in purchase.payments],
            "item_count": len(purchase.items),
            "total_weight_kg": float(sum((Decimal(i.shipping_weight_kg or 0) for i in purchase.items), ZERO)),
            "total_cbm": float(sum((Decimal(i.shipping_cbm or 0) for i in purchase.items), ZERO)),
        } for purchase in purchases],
        "sales": [{
            "id": link.sale.id, "order_id": link.sale.order_id,
            "customer_name": link.sale.customer_name,
            "sale_type": link.sale.sale_type, "status": link.sale.order_status,
            "batch_id": link.sale.batch_id,
            "item_count": len(link.sale.items),
        } for link in sale_links],
        "expenses": expenses,
    }


def list_packing_orders():
    return [packing_order_json(order) for order in PackingOrder.query.order_by(PackingOrder.updated_at.desc()).limit(100).all()]
