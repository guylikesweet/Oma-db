"""Stock-intake packing orders and shared expense allocation."""
from datetime import datetime
from decimal import Decimal, InvalidOperation, ROUND_HALF_UP
import secrets

from app import db
from app.models import (
    PackingOrder, PackingOrderPurchase, PackingOrderExpense,
    PackingOrderExpenseAllocation, PackingOrderSale, StockPurchase, StockPurchaseExpense,
    StockPurchaseEvent, Sale, InventoryLot, InventoryLotConsumption,
)
from app.services.stock_costing import _refresh_purchase_costs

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


def _rebuild_expense_allocations(order, expense):
    purchases = _purchases(order)
    if not purchases:
        raise PackingOrderError("Add stock intakes before recording shared packing expenses.")
    _assert_costs_not_consumed([purchase.id for purchase in purchases])

    StockPurchaseExpense.query.filter_by(packing_order_expense_id=expense.id).delete(synchronize_session=False)
    PackingOrderExpenseAllocation.query.filter_by(expense_id=expense.id).delete(synchronize_session=False)
    db.session.flush()

    entries = [(purchase, item) for purchase in purchases for item in sorted(purchase.items, key=lambda row: row.id)]
    if not entries:
        raise PackingOrderError("The selected stock intakes have no product lines to allocate.")

    if expense.allocation_basis == "weight":
        weights = [Decimal(item.shipping_weight_kg or 0) for _, item in entries]
    elif expense.allocation_basis == "cbm":
        weights = [Decimal(item.shipping_cbm or 0) for _, item in entries]
    else:
        per_purchase = {
            purchase.id: [item for member, item in entries if member.id == purchase.id]
            for purchase in purchases
        }
        weights = [
            Decimal("1") / Decimal(len(purchases)) / Decimal(len(per_purchase[purchase.id]))
            for purchase, item in entries
        ]

    label = "true weight" if expense.allocation_basis == "weight" else "CBM"
    if expense.allocation_basis in {"weight", "cbm"} and any(value <= ZERO for value in weights):
        raise PackingOrderError(f"Every included stock product line needs a positive {label} for this allocation basis.")
    total_basis = sum(weights, ZERO)
    if total_basis <= ZERO:
        raise PackingOrderError(f"{label} must be recorded before using this allocation basis.")

    total_cents = int((Decimal(expense.amount_ngn) * 100).to_integral_value(rounding=ROUND_HALF_UP))
    allocated_cents = 0
    for index, ((purchase, item), weight) in enumerate(zip(entries, weights)):
        if index == len(entries) - 1:
            cents = total_cents - allocated_cents
        else:
            cents = int((Decimal(total_cents) * weight / total_basis).to_integral_value(rounding=ROUND_HALF_UP))
            allocated_cents += cents
        allocated = (Decimal(cents) / 100).quantize(CENT)
        db.session.add(PackingOrderExpenseAllocation(
            expense_id=expense.id, purchase_item_id=item.id, amount_ngn=allocated,
        ))
        if allocated > ZERO:
            derived = StockPurchaseExpense(
                purchase_id=purchase.id,
                purchase_item_id=item.id,
                packing_order_expense_id=expense.id,
                category="packing",
                description=f"Packing order {order.reference}: {expense.description}",
                amount_original=allocated,
                currency="NGN",
                exchange_rate=Decimal("1"),
                amount_ngn=allocated,
                funding_source=expense.funding_source,
                paid_at=expense.paid_at,
                created_by_user_id=expense.created_by_user_id,
            )
            db.session.add(derived)
            purchase.events.append(StockPurchaseEvent(
                event_type="shared_packing_cost_allocated",
                event_at=expense.paid_at,
                details=f"{order.reference}: {expense.description} • ₦{allocated}",
                actor_user_id=expense.created_by_user_id,
            ))
    db.session.flush()
    db.session.expire(expense, ["allocations"])
    for purchase in purchases:
        db.session.expire(purchase, ["expenses"])
        _refresh_purchase_costs(purchase)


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
    for expense in order.expenses:
        _rebuild_expense_allocations(order, expense)
    db.session.expire(purchase, ["expenses"])
    _refresh_purchase_costs(purchase)
    purchase.events.append(StockPurchaseEvent(
        event_type="packing_order_removed", event_at=datetime.utcnow(),
        details=f"Removed from packing order {order.reference}", actor_user_id=actor_id,
    ))
    order.updated_at = datetime.utcnow()
    return order


def record_packing_order_expense(order, data, actor_id):
    if order.status != "draft":
        raise PackingOrderError("A packed order is locked; no new costs can be added.")
    amount = _amount(data.get("amount_ngn", data.get("amount")))
    basis = str(data.get("allocation_basis") or "").strip().lower()
    if basis not in {"weight", "cbm", "equal"}:
        raise PackingOrderError("Choose weight, CBM or equal allocation.")
    description = str(data.get("description") or "Shared packing expense").strip()
    if not description or len(description) > 255:
        raise PackingOrderError("Expense description is required and must be 255 characters or fewer.")
    funding = str(data.get("funding_source") or "business").lower()
    if funding not in {"business", "other"}:
        raise PackingOrderError("Funding source must be business or other.")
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
    if len(order.purchases) < 2:
        raise PackingOrderError("A packing order needs at least two stock intakes.")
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
            item = allocation.purchase_item
            allocations.append({
                "purchase_item_id": item.id, "purchase_id": item.purchase_id,
                "supplier_name": item.purchase.supplier_name,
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
    return {
        "id": order.id, "reference": order.reference, "name": order.name,
        "status": order.status, "notes": order.notes,
        "created_at": order.created_at.isoformat(), "updated_at": order.updated_at.isoformat(),
        "purchases": [{
            "id": purchase.id, "reference": purchase.reference,
            "supplier_name": purchase.supplier_name, "status": purchase.status,
            "item_count": len(purchase.items),
            "total_weight_kg": float(sum((Decimal(i.shipping_weight_kg or 0) for i in purchase.items), ZERO)),
            "total_cbm": float(sum((Decimal(i.shipping_cbm or 0) for i in purchase.items), ZERO)),
        } for purchase in purchases],
        "sales": [{
            "id": link.sale.id, "order_id": link.sale.order_id,
            "customer_name": link.sale.customer_name,
            "sale_type": link.sale.sale_type, "status": link.sale.order_status,
            "item_count": len(link.sale.items),
        } for link in sale_links],
        "expenses": expenses,
    }


def list_packing_orders():
    return [packing_order_json(order) for order in PackingOrder.query.order_by(PackingOrder.updated_at.desc()).limit(100).all()]
