"""Progressive stock procurement, cost allocation and sale-ready inventory."""
from datetime import date, datetime, timedelta
from decimal import Decimal, InvalidOperation, ROUND_HALF_UP
import secrets

from app import db
from app.models import (
    Product, StockPurchase, StockPurchaseItem, StockPurchasePayment,
    StockPurchaseExpense, StockPurchaseEvent, StockReceipt, InventoryLot,
)
from app.services.rates import get_rate_for_month, get_air_rate_for_month, get_rate_per_kg

CENT = Decimal("0.01")
ZERO = Decimal("0")


class StockCostingError(ValueError):
    pass


def _decimal(value, label, *, minimum=None, maximum=None, allow_zero=True):
    try:
        result = Decimal(str(value))
    except (InvalidOperation, TypeError, ValueError):
        raise StockCostingError(f"Enter a valid {label}.")
    if not result.is_finite() or (minimum is not None and result < minimum):
        raise StockCostingError(f"Enter a valid {label}.")
    if maximum is not None and result > maximum:
        raise StockCostingError(f"{label.capitalize()} cannot exceed {maximum}.")
    if not allow_zero and result <= 0:
        raise StockCostingError(f"{label.capitalize()} must be greater than zero.")
    return result


def _date(value, label, default=None):
    if value in (None, ""):
        return default
    try:
        return date.fromisoformat(str(value)[:10])
    except ValueError:
        raise StockCostingError(f"Enter a valid {label} date.")


def _datetime(value, label, default=None):
    if value in (None, ""):
        return default
    try:
        parsed = datetime.fromisoformat(str(value).replace("Z", "+00:00"))
        return parsed.replace(tzinfo=None) if parsed.tzinfo else parsed
    except ValueError:
        raise StockCostingError(f"Enter a valid {label} date and time.")


def _ngn(amount, rate):
    result = (amount * rate).quantize(CENT, rounding=ROUND_HALF_UP)
    if result > Decimal("999999999999.99"):
        raise StockCostingError("The converted NGN amount exceeds the supported database range.")
    return result


def _integer(value, label, *, default=0, minimum=0, maximum=2147483647):
    if value in (None, ""):
        value = default
    if isinstance(value, bool):
        raise StockCostingError(f"Enter a valid {label}.")
    if isinstance(value, float) and not value.is_integer():
        raise StockCostingError(f"Enter a valid {label}.")
    try:
        result = int(value)
    except (TypeError, ValueError, OverflowError):
        raise StockCostingError(f"Enter a valid {label}.")
    if result < minimum or result > maximum:
        raise StockCostingError(f"{label.capitalize()} must be between {minimum} and {maximum}.")
    return result


def _shipping_snapshot(product, data, purchase_date):
    """Calculate and freeze one stock line's inbound shipping cost in NGN."""
    # Compatibility for older API clients: only new stock-intake UI submissions
    # send an explicit method; retain zero-cost legacy semantics otherwise.
    if "shipping_method" not in data:
        return {
            "shipping_method": "sea", "shipping_weight_kg": ZERO,
            "shipping_cbm": ZERO, "shipping_rate": ZERO,
            "packing_rate": ZERO, "shipping_cost_total": ZERO,
            "batch_freight_pending": False,
        }
    method = str(data.get("shipping_method") or "").strip().lower()
    aliases = {"normal_air": "normal", "air": "normal", "express_air": "express"}
    method = aliases.get(method, method)
    if method not in {"sea", "normal", "express"}:
        raise StockCostingError("Choose Sea, Normal Air or Express Air for this product.")
    quantity = _integer(data.get("quantity_ordered"), "ordered quantity", minimum=1)
    weight = _decimal(
        data.get("shipping_weight_kg", product.actual_weight_kg or 0),
        "true product weight (kg)", minimum=ZERO, maximum=Decimal("99999999.999"),
    ) * quantity
    cbm = _decimal(
        data.get("shipping_cbm", product.cbm or 0),
        "product CBM", minimum=ZERO, maximum=Decimal("99999999.999999"),
    ) * quantity
    if weight > Decimal("99999999999.999") or cbm > Decimal("99999999.999999"):
        raise StockCostingError("The total shipping weight or CBM exceeds the supported database range.")
    if method == "sea" and cbm <= 0:
        raise StockCostingError(f"Add valid dimensions/CBM to {product.name} before selecting a Sea shipment batch.")
    if weight <= 0:
        raise StockCostingError(f"Add the true weight (kg) to {product.name} before selecting a shipping batch.")
    # Sea collects its packing-weight expense at intake and settles CBM freight
    # on batch arrival. Air collects no intake packing expense; its true-weight
    # freight is settled once at batch arrival using the monthly Air rate.
    freight_rate = ZERO
    if method == "sea":
        packing_rate = _decimal(
            get_rate_per_kg(), "Sea packing rate",
            minimum=ZERO, maximum=Decimal("999999999999.99"),
        )
        total = weight * packing_rate
    else:
        packing_rate = ZERO
        total = ZERO
    if total > Decimal("999999999999.99"):
        raise StockCostingError("The calculated shipping cost exceeds the supported database range.")
    return {
        "shipping_method": method, "shipping_weight_kg": weight,
        "shipping_cbm": cbm, "shipping_rate": freight_rate,
        "packing_rate": packing_rate,
        "shipping_cost_total": total.quantize(CENT, rounding=ROUND_HALF_UP),
        "batch_freight_pending": True,
    }


def refresh_product_inventory_cost(product):
    """Refresh catalogue averages while preserving stable costs for legacy stock."""
    lots = InventoryLot.query.filter_by(product_id=product.id).filter(
        InventoryLot.remaining_quantity > 0
    ).all()
    layered_quantity = sum(lot.remaining_quantity for lot in lots)
    legacy_quantity = max(0, int(product.stock or 0) - layered_quantity)
    total_quantity = layered_quantity + legacy_quantity

    def _refresh_selling_price():
        margin = Decimal(str(product.target_margin_percent)) if product.target_margin_percent is not None else None
        markup = Decimal(str(product.markup_percent or 0))
        if margin is not None and ZERO <= margin < Decimal("100"):
            product.selling_price = (
                product.cost / (Decimal("1") - margin / Decimal("100"))
            ).quantize(CENT, rounding=ROUND_HALF_UP)
        elif markup > ZERO:
            product.selling_price = (
                product.cost * (Decimal("1") + markup / Decimal("100"))
            ).quantize(CENT, rounding=ROUND_HALF_UP)

    if total_quantity <= 0:
        product.legacy_cost_snapshot = None
        product.legacy_supplier_cost_snapshot = None
        product.legacy_inbound_shipping_cost_snapshot = None
        return

    if not lots:
        # Once the last lot is consumed, revert the catalogue to the remaining
        # legacy stock baseline rather than leaving a stale mixed-stock average.
        if legacy_quantity and product.legacy_cost_snapshot is not None:
            product.cost = Decimal(product.legacy_cost_snapshot)
            product.supplier_cost = Decimal(product.legacy_supplier_cost_snapshot or 0)
            product.inbound_shipping_cost = Decimal(product.legacy_inbound_shipping_cost_snapshot or 0)
            _refresh_selling_price()
        return

    cost_total = sum((Decimal(lot.unit_cost or 0) * lot.remaining_quantity for lot in lots), ZERO)
    supplier_total = sum((
        Decimal(lot.supplier_cost_total or 0) / Decimal(lot.received_quantity)
        * lot.remaining_quantity for lot in lots if lot.received_quantity
    ), ZERO)
    shipping_total = sum((
        Decimal(lot.shipping_cost_total or 0) / Decimal(lot.received_quantity)
        * lot.remaining_quantity for lot in lots if lot.received_quantity
    ), ZERO)

    if legacy_quantity:
        # Snapshot the pre-lot catalogue cost once. Never use the already
        # averaged Product.cost as the baseline on subsequent refreshes.
        if product.legacy_cost_snapshot is None:
            product.legacy_cost_snapshot = Decimal(product.cost or 0)
            product.legacy_supplier_cost_snapshot = Decimal(product.supplier_cost or 0)
            product.legacy_inbound_shipping_cost_snapshot = Decimal(product.inbound_shipping_cost or 0)
        cost_total += Decimal(product.legacy_cost_snapshot or 0) * legacy_quantity
        supplier_total += Decimal(product.legacy_supplier_cost_snapshot or 0) * legacy_quantity
        shipping_total += Decimal(product.legacy_inbound_shipping_cost_snapshot or 0) * legacy_quantity
    else:
        product.legacy_cost_snapshot = None
        product.legacy_supplier_cost_snapshot = None
        product.legacy_inbound_shipping_cost_snapshot = None

    product.cost = (cost_total / Decimal(total_quantity)).quantize(CENT, rounding=ROUND_HALF_UP)
    product.supplier_cost = (supplier_total / Decimal(total_quantity)).quantize(CENT, rounding=ROUND_HALF_UP)
    product.inbound_shipping_cost = (shipping_total / Decimal(total_quantity)).quantize(CENT, rounding=ROUND_HALF_UP)
    _refresh_selling_price()

def _refresh_purchase_status(purchase):
    items = list(purchase.items)
    if not items:
        purchase.status = "in_progress"
        return
    any_received = False
    any_ready = False
    all_received = True
    all_processed = True
    for item in items:
        receipts = [r for r in purchase.receipts if r.purchase_item_id == item.id]
        received = sum(r.quantity_received for r in receipts)
        ready_or_damaged = sum(r.quantity_sale_ready + r.quantity_damaged for r in receipts)
        any_received = any_received or received > 0
        any_ready = any_ready or any(r.quantity_sale_ready > 0 for r in receipts)
        all_received = all_received and received >= item.quantity_ordered
        all_processed = all_processed and ready_or_damaged >= item.quantity_ordered
    if all_processed:
        purchase.status = "sale_ready"
    elif any_ready:
        purchase.status = "partially_sale_ready"
    elif all_received:
        purchase.status = "received"
    elif any_received:
        purchase.status = "partially_received"
    else:
        purchase.status = "in_progress"


def _record_event(purchase, event_type, event_at=None, details=None, actor_id=None):
    db.session.add(StockPurchaseEvent(
        purchase_id=purchase.id,
        event_type=event_type,
        event_at=event_at or datetime.utcnow(),
        details=str(details or "")[:1000] or None,
        actor_user_id=actor_id,
    ))


def add_stock_purchase_item(purchase, data, actor_id):
    if purchase.status == "cancelled":
        raise StockCostingError("Cancelled purchases cannot be changed.")
    try:
        product_id = _integer(data.get("product_id"), "product", minimum=1)
        quantity = _integer(data.get("quantity_ordered"), "ordered quantity", minimum=1)
    except (TypeError, ValueError):
        raise StockCostingError("Choose a product and enter its ordered quantity.")
    product = Product.query.filter_by(id=product_id).with_for_update().first()
    if not product:
        raise StockCostingError("The selected product no longer exists.")
    if quantity <= 0:
        raise StockCostingError("Quantity must be greater than zero.")
    unit_cost = _decimal(data.get("supplier_unit_cost"), "supplier unit cost", minimum=ZERO, maximum=Decimal("9999999999.9999"))
    shipping = _shipping_snapshot(product, data, purchase.purchase_date)
    storage_rate = _decimal(data.get("storage_rate_per_cbm_day", 0), "storage rate", minimum=ZERO, maximum=Decimal("9999999999.9999"))
    grace = _integer(data.get("storage_grace_days", 0), "storage grace days")
    if purchase.storage_mode == "rate" and storage_rate > 0 and not product.cbm:
        raise StockCostingError(f"Add dimensions to {product.name} before using CBM-based storage.")
    if StockPurchaseItem.query.filter_by(purchase_id=purchase.id, product_id=product.id).first():
        raise StockCostingError("This product is already on the purchase. Update the existing line instead.")
    item = StockPurchaseItem(
        purchase_id=purchase.id, product_id=product.id,
        product_name_snapshot=product.name, quantity_ordered=quantity,
        supplier_unit_cost=unit_cost, storage_rate_per_cbm_day=storage_rate,
        storage_grace_days=grace, **shipping,
    )
    purchase.items.append(item)
    purchase.updated_at = datetime.utcnow()
    _refresh_purchase_status(purchase)
    _record_event(purchase, "item_added", details=f"{product.name}: {quantity} ordered", actor_id=actor_id)
    db.session.flush()
    _refresh_purchase_costs(purchase)
    return item


def create_stock_purchase(data, actor_id):
    supplier = str(data.get("supplier_name") or "").strip()
    if not supplier:
        raise StockCostingError("Supplier is required.")
    if len(supplier) > 255:
        raise StockCostingError("Supplier name must be 255 characters or fewer.")
    supplier_phone = str(data.get("supplier_phone") or "").strip() or None
    if supplier_phone and len(supplier_phone) > 80:
        raise StockCostingError("Supplier phone must be 80 characters or fewer.")
    currency = str(data.get("currency") or "CNY").upper().strip()
    if not currency or len(currency) > 8:
        raise StockCostingError("Enter a valid currency code of 8 characters or fewer.")
    rate = _decimal(data.get("exchange_rate", 1), "exchange rate", minimum=Decimal("0.000001"), maximum=Decimal("99999999.999999"), allow_zero=False)
    capital_rate = _decimal(data.get("capital_rate_percent", 0), "annual capital rate", minimum=ZERO, maximum=Decimal("9999.9999"))
    storage_mode = str(data.get("storage_mode") or "actual").lower()
    if storage_mode not in ("actual", "rate"):
        raise StockCostingError("Storage mode must be actual or rate.")
    items_data = data.get("items") or []
    if not isinstance(items_data, list) or not items_data:
        raise StockCostingError("Add at least one product.")
    purchase = StockPurchase(
        reference="STK-" + secrets.token_hex(4).upper(),
        supplier_name=supplier,
        supplier_phone=supplier_phone,
        purchase_date=_date(data.get("purchase_date"), "purchase", date.today()),
        currency=currency,
        exchange_rate=rate,
        capital_rate_percent=capital_rate,
        storage_mode=storage_mode,
        notes=str(data.get("notes") or "").strip() or None,
        created_by_user_id=actor_id,
    )
    db.session.add(purchase)
    db.session.flush()
    seen = set()
    for row in items_data:
        if not isinstance(row, dict):
            raise StockCostingError("Each stock item must be a valid product entry.")
        try:
            product_id = _integer(row.get("product_id"), "product", minimum=1)
            qty = _integer(row.get("quantity_ordered"), "ordered quantity", minimum=1)
        except (TypeError, ValueError):
            raise StockCostingError("Each stock item needs a valid product and quantity.")
        product = Product.query.filter_by(id=product_id).with_for_update().first()
        if not product:
            raise StockCostingError("A selected product no longer exists.")
        if qty <= 0:
            raise StockCostingError("Purchase quantity must be greater than zero.")
        if product_id in seen:
            raise StockCostingError("Add each product once per purchase; combine its quantity.")
        seen.add(product_id)
        unit_cost = _decimal(row.get("supplier_unit_cost"), "supplier unit cost", minimum=ZERO, maximum=Decimal("9999999999.9999"))
        shipping = _shipping_snapshot(product, row, purchase.purchase_date)
        storage_rate = _decimal(row.get("storage_rate_per_cbm_day", 0), "storage rate", minimum=ZERO, maximum=Decimal("9999999999.9999"))
        grace = _integer(row.get("storage_grace_days", 0), "storage grace days")
        if storage_mode == "rate" and storage_rate > 0 and not product.cbm:
            raise StockCostingError(f"Add dimensions to {product.name} before using CBM-based storage.")
        db.session.add(StockPurchaseItem(
            purchase_id=purchase.id, product_id=product.id,
            product_name_snapshot=product.name, quantity_ordered=qty,
            supplier_unit_cost=unit_cost, storage_rate_per_cbm_day=storage_rate,
            storage_grace_days=grace, **shipping,
        ))
    purchase.status = "in_progress"
    db.session.flush()
    _record_event(purchase, "purchase_created", purchase.created_at, f"{len(items_data)} product line(s)", actor_id)
    db.session.flush()
    return purchase


def update_stock_purchase(purchase, data, actor_id=None):
    if purchase.status == "cancelled":
        raise StockCostingError("Cancelled purchases cannot be edited.")
    financial_fields = {"purchase_date", "exchange_rate", "capital_rate_percent", "storage_mode"}
    if financial_fields.intersection(data):
        from app.models import PackingOrderPurchase
        has_receipts = bool(purchase.receipts)
        has_packing = PackingOrderPurchase.query.filter_by(purchase_id=purchase.id).first() is not None
        if has_receipts or has_packing or purchase.shipment_batch_id is not None:
            raise StockCostingError(
                "Financial intake terms are locked after goods are received, packed or assigned to a shipment batch. "
                "Only supplier contact details and notes can still be corrected."
            )
        if purchase.payments or purchase.expenses:
            raise StockCostingError(
                "Financial intake terms cannot be changed after payments or expenses have been recorded. "
                "Correct the original ledger entries instead."
            )
    if "supplier_name" in data:
        value = str(data.get("supplier_name") or "").strip()
        if not value:
            raise StockCostingError("Supplier is required.")
        if len(value) > 255:
            raise StockCostingError("Supplier name must be 255 characters or fewer.")
        purchase.supplier_name = value
    if "supplier_phone" in data:
        phone = str(data.get("supplier_phone") or "").strip() or None
        if phone and len(phone) > 80:
            raise StockCostingError("Supplier phone must be 80 characters or fewer.")
        purchase.supplier_phone = phone
    if "notes" in data:
        purchase.notes = str(data.get("notes") or "").strip() or None
    if "purchase_date" in data:
        purchase.purchase_date = _date(data["purchase_date"], "purchase", purchase.purchase_date)
    if "exchange_rate" in data:
        purchase.exchange_rate = _decimal(
            data["exchange_rate"], "exchange rate",
            minimum=Decimal("0.000001"), maximum=Decimal("99999999.999999"),
            allow_zero=False,
        )
    if "capital_rate_percent" in data:
        purchase.capital_rate_percent = _decimal(
            data["capital_rate_percent"], "annual capital rate",
            minimum=ZERO, maximum=Decimal("9999.9999"),
        )
    if "storage_mode" in data:
        mode = str(data["storage_mode"]).lower()
        if mode not in ("actual", "rate"):
            raise StockCostingError("Storage mode must be actual or rate.")
        purchase.storage_mode = mode
    purchase.updated_at = datetime.utcnow()
    _record_event(purchase, "purchase_updated", details="Purchase details updated", actor_id=actor_id)
    _refresh_purchase_costs(purchase)


def update_stock_purchase_item(purchase, item_id, data, actor_id=None):
    """Correct an intake line only before it enters receipts, packing or shipment."""
    from app.models import PackingOrderPurchase
    if purchase.status == "cancelled":
        raise StockCostingError("Cancelled purchases cannot be edited.")
    if purchase.shipment_batch_id is not None or PackingOrderPurchase.query.filter_by(purchase_id=purchase.id).first():
        raise StockCostingError("Product lines are locked after packing or shipment assignment.")
    if purchase.receipts or purchase.payments or purchase.expenses:
        raise StockCostingError(
            "Product lines are locked after a receipt, payment or expense exists. "
            "Use a controlled correction so inventory and financial history remain traceable."
        )
    item = StockPurchaseItem.query.filter_by(id=item_id, purchase_id=purchase.id).with_for_update().first()
    if item is None:
        raise StockCostingError("The selected stock-intake line does not exist.")
    product_id = _integer(data.get("product_id", item.product_id), "product", minimum=1)
    product = Product.query.filter_by(id=product_id).with_for_update().first()
    if product is None:
        raise StockCostingError("The selected product no longer exists.")
    duplicate = StockPurchaseItem.query.filter(
        StockPurchaseItem.purchase_id == purchase.id,
        StockPurchaseItem.product_id == product_id,
        StockPurchaseItem.id != item.id,
    ).first()
    if duplicate:
        raise StockCostingError("This product is already on the purchase. Edit its existing line instead.")
    payload = {
        "product_id": product_id,
        "quantity_ordered": data.get("quantity_ordered", item.quantity_ordered),
        "supplier_unit_cost": data.get("supplier_unit_cost", item.supplier_unit_cost),
        "shipping_method": data.get("shipping_method", item.shipping_method),
        "shipping_weight_kg": data.get("shipping_weight_kg", product.actual_weight_kg or 0),
        "shipping_cbm": data.get("shipping_cbm", product.cbm or 0),
    }
    quantity = _integer(payload["quantity_ordered"], "ordered quantity", minimum=1)
    unit_cost = _decimal(payload["supplier_unit_cost"], "supplier unit cost", minimum=ZERO, maximum=Decimal("9999999999.9999"))
    shipping = _shipping_snapshot(product, {**payload, "quantity_ordered": quantity}, purchase.purchase_date)
    item.product_id = product.id
    item.product_name_snapshot = product.name
    item.quantity_ordered = quantity
    item.supplier_unit_cost = unit_cost
    for key, value in shipping.items():
        setattr(item, key, value)
    if "storage_rate_per_cbm_day" in data:
        item.storage_rate_per_cbm_day = _decimal(
            data["storage_rate_per_cbm_day"], "storage rate",
            minimum=ZERO, maximum=Decimal("9999999999.9999"),
        )
    if "storage_grace_days" in data:
        item.storage_grace_days = _integer(data["storage_grace_days"], "storage grace days")
    purchase.updated_at = datetime.utcnow()
    _record_event(
        purchase, "item_corrected",
        details=f"Corrected stock-intake line #{item.id}: {product.name}, quantity {quantity}",
        actor_id=actor_id,
    )
    db.session.flush()
    _refresh_purchase_costs(purchase)
    return item


def delete_stock_purchase(purchase, actor_id=None):
    """Delete only an untouched draft; preserve every record with financial or stock history."""
    from app.models import PackingOrderPurchase, StockPurchaseEvent
    if purchase.status == "cancelled":
        raise StockCostingError("Cancelled stock intakes cannot be deleted; retain the cancellation history.")
    if purchase.shipment_batch_id is not None:
        raise StockCostingError("A stock intake assigned to a shipment batch cannot be deleted.")
    if PackingOrderPurchase.query.filter_by(purchase_id=purchase.id).first():
        raise StockCostingError("Remove this stock intake from its draft packing order before deleting it.")
    if purchase.receipts or purchase.payments or purchase.expenses:
        raise StockCostingError(
            "This intake has receipts, payments or expenses. It cannot be deleted because that would erase "
            "inventory or financial history. Use a controlled cancellation/correction instead."
        )
    if InventoryLot.query.filter_by(purchase_id=purchase.id).first():
        raise StockCostingError("This intake has inventory lots and cannot be deleted.")
    reference = purchase.reference
    purchase_id = purchase.id
    StockPurchaseEvent.query.filter_by(purchase_id=purchase_id).delete(synchronize_session=False)
    db.session.delete(purchase)
    db.session.flush()
    return {"id": purchase_id, "reference": reference}


def record_stock_payment(purchase, data, actor_id):
    # "Mark fully paid" is calculated on the server while holding the intake
    # row lock. This prevents a stale screen or concurrent payment from
    # creating an accidental supplier overpayment.
    if data.get("pay_full_balance") is True:
        locked_purchase = (
            StockPurchase.query.filter_by(id=purchase.id).with_for_update().first()
        )
        if locked_purchase is None:
            raise StockCostingError("This stock intake no longer exists.")
        purchase = locked_purchase
        invoice_total = sum((
            Decimal(item.supplier_unit_cost or 0)
            * Decimal(item.quantity_ordered)
            * Decimal(purchase.exchange_rate)
            for item in purchase.items
        ), ZERO).quantize(CENT, rounding=ROUND_HALF_UP)
        already_paid = sum((
            Decimal(payment.amount_ngn or 0) for payment in purchase.payments
        ), ZERO)
        outstanding = max(ZERO, invoice_total - already_paid).quantize(
            CENT, rounding=ROUND_HALF_UP
        )
        if outstanding <= ZERO:
            raise StockCostingError("This supplier has no outstanding balance on this stock intake.")
        # Store this settlement in NGN at rate 1 so the ledger records the
        # exact outstanding naira amount, independent of the intake currency.
        data = {
            **data,
            "amount": str(outstanding),
            "currency": "NGN",
            "exchange_rate": "1",
            "note": str(data.get("note") or "Full outstanding supplier balance settled."),
        }
    original = _decimal(data.get("amount"), "payment amount", minimum=ZERO, maximum=Decimal("999999999999.99"), allow_zero=False)
    rate = _decimal(data.get("exchange_rate", purchase.exchange_rate), "exchange rate", minimum=Decimal("0.000001"), maximum=Decimal("99999999.999999"), allow_zero=False)
    currency = str(data.get("currency") or purchase.currency).upper().strip()
    if not currency or len(currency) > 8:
        raise StockCostingError("Enter a valid currency code of 8 characters or fewer.")
    transaction_reference = str(data.get("transaction_reference") or "").strip() or None
    note = str(data.get("note") or "").strip() or None
    if transaction_reference and len(transaction_reference) > 160:
        raise StockCostingError("Transaction reference must be 160 characters or fewer.")
    if note and len(note) > 500:
        raise StockCostingError("Payment note must be 500 characters or fewer.")
    source = str(data.get("funding_source") or "business").lower()
    if source not in ("business", "other"):
        raise StockCostingError("Funding source must be business or other.")
    paid_at = _datetime(data.get("paid_at"), "payment", datetime.utcnow())
    method = str(data.get("payment_method") or "bank_transfer").lower().strip()
    if method not in {"bank_transfer", "pos", "cash", "ussd", "other"}:
        raise StockCostingError("Choose a valid payment method.")
    payment = StockPurchasePayment(
        purchase_id=purchase.id, amount_original=original, currency=currency,
        exchange_rate=rate, amount_ngn=_ngn(original, rate),
        funding_source=source, payment_method=method,
        transaction_reference=transaction_reference,
        paid_at=paid_at, note=note,
        created_by_user_id=actor_id,
    )
    purchase.payments.append(payment)
    db.session.flush()
    _record_event(purchase, "payment_recorded", paid_at, f"{payment.amount_ngn} NGN • {source}", actor_id)
    db.session.flush()
    _refresh_purchase_costs(purchase)
    return payment


def record_stock_expense(purchase, data, actor_id):
    category = str(data.get("category") or "").lower().strip()
    allowed = {"shipping", "clearing", "duty", "handling", "storage", "other"}
    if category not in allowed:
        raise StockCostingError("Choose a valid expense category.")
    if category == "storage" and purchase.storage_mode != "actual":
        raise StockCostingError("This purchase uses rate-based storage; do not add a second storage invoice.")
    is_estimate = bool(data.get("is_estimate", False))
    service_from = _date(data.get("service_from"), "storage start") if category == "storage" else None
    service_to = _date(data.get("service_to"), "storage end") if category == "storage" else None
    if category == "storage" and not is_estimate and (service_from is None or service_to is None or service_to < service_from):
        raise StockCostingError("Storage invoices need a valid service start and end date.")
    if category != "storage" and purchase.storage_mode == "rate" and category == "other" and "storage" in str(data.get("description") or "").lower():
        raise StockCostingError("Storage is already calculated from the configured daily rate.")
    original = _decimal(data.get("amount"), "expense amount", minimum=ZERO, maximum=Decimal("999999999999.99"), allow_zero=False)
    rate = _decimal(data.get("exchange_rate", purchase.exchange_rate), "exchange rate", minimum=Decimal("0.000001"), maximum=Decimal("99999999.999999"), allow_zero=False)
    source = str(data.get("funding_source") or "business").lower()
    if source not in ("business", "other"):
        raise StockCostingError("Funding source must be business or other.")
    actualizes_id = data.get("actualizes_expense_id")
    if actualizes_id not in (None, ""):
        estimate_id = _integer(actualizes_id, "estimate reference", minimum=1)
        estimate = StockPurchaseExpense.query.filter_by(
            id=estimate_id, purchase_id=purchase.id, is_estimate=True
        ).first()
        already_actualized = StockPurchaseExpense.query.filter_by(
            purchase_id=purchase.id, actualizes_expense_id=estimate.id, is_estimate=False
        ).first() if estimate else None
        if not estimate or already_actualized:
            raise StockCostingError("Choose an open estimate from this purchase.")
    if is_estimate and actualizes_id:
        raise StockCostingError("An estimate cannot replace another estimate.")
    paid_at = None if is_estimate else _datetime(data.get("paid_at"), "expense", datetime.utcnow())
    currency = str(data.get("currency") or purchase.currency).upper().strip()
    description = str(data.get("description") or "").strip() or None
    if not currency or len(currency) > 8:
        raise StockCostingError("Enter a valid currency code of 8 characters or fewer.")
    if description and len(description) > 255:
        raise StockCostingError("Expense description must be 255 characters or fewer.")
    expense = StockPurchaseExpense(
        purchase_id=purchase.id, category=category,
        description=description,
        amount_original=original, currency=currency,
        exchange_rate=rate, amount_ngn=_ngn(original, rate), funding_source=source,
        paid_at=paid_at,
        service_from=service_from, service_to=service_to,
        is_estimate=is_estimate, actualizes_expense_id=estimate_id if actualizes_id not in (None, "") else None,
        created_by_user_id=actor_id,
    )
    purchase.expenses.append(expense)
    db.session.flush()
    _record_event(purchase, "expense_estimated" if is_estimate else "expense_recorded",
                  paid_at or datetime.utcnow(), f"{category}: {expense.amount_ngn} NGN", actor_id)
    db.session.flush()
    _refresh_purchase_costs(purchase)
    return expense


def receive_stock(purchase, data, actor_id):
    item_id = _integer(data.get("purchase_item_id"), "purchase item", minimum=1)
    quantity = _integer(data.get("quantity_received"), "received quantity", minimum=1)
    damaged = _integer(data.get("quantity_damaged", 0), "damaged quantity", minimum=0)
    item = StockPurchaseItem.query.filter_by(id=item_id, purchase_id=purchase.id).with_for_update().first()
    if not item:
        raise StockCostingError("This product is not part of the selected purchase.")
    already = sum(r.quantity_received for r in purchase.receipts if r.purchase_item_id == item.id)
    if quantity <= 0 or damaged < 0 or damaged > quantity or already + quantity > item.quantity_ordered:
        raise StockCostingError("Received and damaged quantities exceed the outstanding purchase quantity.")
    arrived = _datetime(data.get("arrived_at"), "arrival", datetime.utcnow())
    warehouse_reference = str(data.get("warehouse_reference") or "").strip() or None
    note = str(data.get("note") or "").strip() or None
    if warehouse_reference and len(warehouse_reference) > 160:
        raise StockCostingError("Warehouse reference must be 160 characters or fewer.")
    if note and len(note) > 500:
        raise StockCostingError("Receipt note must be 500 characters or fewer.")
    receipt = StockReceipt(
        purchase_id=purchase.id, purchase_item_id=item.id,
        quantity_received=quantity, quantity_damaged=damaged,
        arrived_at=arrived, warehouse_reference=warehouse_reference,
        note=note, created_by_user_id=actor_id,
    )
    purchase.receipts.append(receipt)
    db.session.flush()
    _record_event(purchase, "goods_received", arrived, f"{quantity} received; {damaged} damaged", actor_id)
    db.session.flush()
    _refresh_purchase_status(purchase)
    purchase.updated_at = datetime.utcnow()
    db.session.flush()
    return receipt


def _refresh_purchase_costs(purchase):
    items = list(purchase.items)
    total_supplier = sum((Decimal(i.supplier_unit_cost or 0) * Decimal(i.quantity_ordered) * purchase.exchange_rate for i in items), ZERO)
    weight_total = total_supplier if total_supplier > 0 else sum((Decimal(i.quantity_ordered) for i in items), ZERO)
    expenses = [e for e in purchase.expenses if not e.is_estimate]
    cost_expenses = [
        e for e in expenses
        if not (purchase.storage_mode == "actual" and e.category == "storage")
    ]
    total_generic_shipping = sum(
        (Decimal(e.amount_ngn) for e in cost_expenses if e.category == "shipping"), ZERO
    )
    # Estimates are planning figures, not cash outflows. Only payments and
    # actually-paid expenses can accrue capital-locking charges.
    all_funded = list(purchase.payments) + [e for e in expenses if not e.is_estimate and e.paid_at is not None]
    for lot in InventoryLot.query.filter_by(purchase_id=purchase.id).all():
        item = lot.purchase_item
        item_supplier = Decimal(item.supplier_unit_cost or 0) * purchase.exchange_rate * Decimal(item.quantity_ordered)
        share = (item_supplier / weight_total) if total_supplier > 0 else (Decimal(item.quantity_ordered) / weight_total)
        generic_expenses = [e for e in cost_expenses if not getattr(e, "purchase_item_id", None)]
        item_expenses = [e for e in cost_expenses if getattr(e, "purchase_item_id", None) == item.id]
        allocated = (
            sum((Decimal(e.amount_ngn) * share for e in generic_expenses), ZERO)
            + sum((Decimal(e.amount_ngn) for e in item_expenses), ZERO)
        )
        # Saved freight snapshots replace generic shipping expense allocation.
        # Shared packing-order allocations are item-specific and remain separate.
        if Decimal(item.shipping_rate or 0) > ZERO or Decimal(item.shipping_cost_total or 0) > ZERO:
            allocated -= total_generic_shipping * share
        lot.supplier_cost_total = (Decimal(item.supplier_unit_cost) * purchase.exchange_rate * lot.received_quantity).quantize(CENT)
        lot.shipping_cost_total = (
            (Decimal(item.shipping_cost_total or 0)
             + Decimal(item.batch_freight_cost_total or 0))
            * Decimal(lot.received_quantity) / Decimal(item.quantity_ordered)
        ).quantize(CENT)
        lot.allocated_expense_total = (allocated * Decimal(lot.received_quantity) / Decimal(item.quantity_ordered)).quantize(CENT)
        capital = ZERO
        if purchase.capital_rate_percent and purchase.capital_rate_percent > 0:
            for outflow in all_funded:
                if outflow.funding_source != "business":
                    continue
                days = max(0, (lot.sale_ready_at.date() - outflow.paid_at.date()).days)
                if getattr(outflow, "purchase_item_id", None):
                    if outflow.purchase_item_id != item.id:
                        continue
                    allocated_outflow = Decimal(outflow.amount_ngn) * Decimal(lot.received_quantity) / Decimal(item.quantity_ordered)
                else:
                    allocated_outflow = Decimal(outflow.amount_ngn) * share * Decimal(lot.received_quantity) / Decimal(item.quantity_ordered)
                capital += allocated_outflow * purchase.capital_rate_percent / Decimal("100") * Decimal(days) / Decimal("365")
        lot.capital_cost_total = capital.quantize(CENT)
        storage = ZERO
        if purchase.storage_mode == "rate" and item.storage_rate_per_cbm_day and item.storage_rate_per_cbm_day > 0:
            days = max(0, (lot.sale_ready_at.date() - lot.received_at.date()).days - item.storage_grace_days)
            cbm = Decimal(item.product.cbm or 0)
            storage = cbm * lot.received_quantity * item.storage_rate_per_cbm_day * days
        elif purchase.storage_mode == "actual":
            storage_expenses = [e for e in expenses if e.category == "storage"]
            for expense in storage_expenses:
                invoice_days = max(1, (expense.service_to - expense.service_from).days + 1)
                overlap_start = max(expense.service_from, lot.received_at.date())
                # Storage stops on the sale-ready date; that date itself is not charged.
                overlap_end = min(expense.service_to, lot.sale_ready_at.date() - timedelta(days=1))
                overlap_days = max(0, (overlap_end - overlap_start).days + 1)
                if overlap_days:
                    storage += (
                        Decimal(expense.amount_ngn) * share
                        * Decimal(lot.received_quantity) / Decimal(item.quantity_ordered)
                        * Decimal(overlap_days) / Decimal(invoice_days)
                    )
        lot.storage_cost_total = storage.quantize(CENT)
        lot.landed_cost_total = (
            lot.supplier_cost_total + lot.shipping_cost_total + lot.allocated_expense_total
            + lot.capital_cost_total + lot.storage_cost_total
        ).quantize(CENT)
        lot.unit_cost = (lot.landed_cost_total / Decimal(lot.received_quantity)).quantize(CENT) if lot.received_quantity else ZERO
    for product_id in {lot.product_id for lot in InventoryLot.query.filter_by(purchase_id=purchase.id).all()}:
        product = Product.query.filter_by(id=product_id).with_for_update().first()
        if product:
            refresh_product_inventory_cost(product)


def mark_stock_sale_ready(purchase, receipt_id, data, actor_id):
    receipt = StockReceipt.query.filter_by(id=receipt_id, purchase_id=purchase.id).with_for_update().first()
    if not receipt:
        raise StockCostingError("Receipt not found.")
    quantity = _integer(data.get("quantity"), "sale-ready quantity", minimum=1)
    available = receipt.quantity_received - receipt.quantity_damaged - receipt.quantity_sale_ready
    if quantity <= 0 or quantity > available:
        raise StockCostingError("Sale-ready quantity exceeds the received, undamaged quantity.")
    ready_at = _datetime(data.get("sale_ready_at"), "sale-ready", datetime.utcnow())
    if ready_at < receipt.arrived_at:
        raise StockCostingError("Sale-ready date cannot be before the arrival date.")
    item = receipt.purchase_item
    lot = InventoryLot(
        purchase_id=purchase.id, purchase_item_id=item.id, receipt_id=receipt.id,
        product_id=item.product_id, received_quantity=quantity, remaining_quantity=quantity,
        received_at=receipt.arrived_at, sale_ready_at=ready_at,
    )
    receipt.quantity_sale_ready += quantity
    db.session.add(lot)
    _record_event(purchase, "sale_ready", ready_at, f"{quantity} units of {item.product_name_snapshot} sale-ready", actor_id)
    item.product.stock = (item.product.stock or 0) + quantity
    db.session.add(__import__("app.models", fromlist=["StockLog"]).StockLog(
        product_id=item.product_id, change_qty=quantity,
        reason=f"Stock purchase {purchase.reference} sale-ready",
    ))
    _refresh_purchase_status(purchase)
    db.session.flush()
    _refresh_purchase_costs(purchase)
    db.session.flush()
    return [lot]


def stock_purchase_json(purchase):
    from app.models import PackingOrderPurchase
    in_packing_order = PackingOrderPurchase.query.filter_by(purchase_id=purchase.id).first() is not None
    lots = InventoryLot.query.filter_by(purchase_id=purchase.id).order_by(InventoryLot.sale_ready_at.asc(), InventoryLot.id.asc()).all()
    supplier_total = sum((Decimal(i.supplier_unit_cost or 0) * purchase.exchange_rate * Decimal(i.quantity_ordered) for i in purchase.items), ZERO)
    supplier_paid = sum((Decimal(p.amount_ngn or 0) for p in purchase.payments), ZERO)
    summary = {
        "supplier_invoice": supplier_total,
        "supplier_paid": supplier_paid,
        "supplier_balance": max(ZERO, supplier_total - supplier_paid),
        "supplier_credit": max(ZERO, supplier_paid - supplier_total),
        "supplier_cost": sum((Decimal(l.supplier_cost_total or 0) for l in lots), ZERO),
        "shipping": sum((Decimal(l.shipping_cost_total or 0) for l in lots), ZERO),
        "other_expenses": sum((Decimal(l.allocated_expense_total or 0) for l in lots), ZERO),
        "capital_locking": sum((Decimal(l.capital_cost_total or 0) for l in lots), ZERO),
        "storage": sum((Decimal(l.storage_cost_total or 0) for l in lots), ZERO),
        "landed_cost": sum((Decimal(l.landed_cost_total or 0) for l in lots), ZERO),
        "sale_ready_units": sum(l.received_quantity for l in lots),
        "available_units": sum(l.remaining_quantity for l in lots),
    }
    return {
        "id": purchase.id, "reference": purchase.reference, "supplier_name": purchase.supplier_name,
        "supplier_phone": purchase.supplier_phone, "purchase_date": purchase.purchase_date.isoformat(),
        "currency": purchase.currency, "exchange_rate": float(purchase.exchange_rate),
        "capital_rate_percent": float(purchase.capital_rate_percent), "storage_mode": purchase.storage_mode,
        "status": purchase.status, "notes": purchase.notes,
        "shipment_batch_id": purchase.shipment_batch_id,
        "is_in_packing_order": in_packing_order,
        "cost_summary": {key: float(value) if isinstance(value, Decimal) else value for key, value in summary.items()},
        "items": [{
            "id": i.id, "product_id": i.product_id, "product_name": i.product_name_snapshot,
            "quantity_ordered": i.quantity_ordered, "supplier_unit_cost": float(i.supplier_unit_cost),
            "shipping_method": i.shipping_method,
            "shipping_weight_kg": float(i.shipping_weight_kg or 0),
            "shipping_cbm": float(i.shipping_cbm or 0),
            "shipping_rate": float(i.shipping_rate or 0),
            "packing_rate": float(i.packing_rate or 0),
            "packing_cost_total": float((i.shipping_weight_kg or ZERO) * (i.packing_rate or ZERO)),
            "batch_freight_pending": bool(i.batch_freight_pending),
            "batch_freight_applied": i.batch_freight_recorded_at is not None,
            "batch_freight_rate": float(i.batch_freight_rate or 0),
            "batch_freight_cost_total": float(i.batch_freight_cost_total or 0),
            "freight_cost_total": float(
                (i.shipping_cost_total or ZERO)
                + (i.batch_freight_cost_total or ZERO)
                - ((i.shipping_weight_kg or ZERO) * (i.packing_rate or ZERO))
            ),
            "shipping_cost_total": float((i.shipping_cost_total or ZERO) + (i.batch_freight_cost_total or ZERO)),
            "quantity_received": sum(r.quantity_received for r in purchase.receipts if r.purchase_item_id == i.id),
            "quantity_sale_ready": sum(r.quantity_sale_ready for r in purchase.receipts if r.purchase_item_id == i.id),
            "storage_rate_per_cbm_day": float(i.storage_rate_per_cbm_day),
            "storage_grace_days": i.storage_grace_days,
        } for i in purchase.items],
        "payments": [{
            "id": p.id, "amount_original": float(p.amount_original), "currency": p.currency,
            "amount_ngn": float(p.amount_ngn), "funding_source": p.funding_source,
            "payment_method": p.payment_method, "transaction_reference": p.transaction_reference,
            "paid_at": p.paid_at.isoformat(),
        } for p in purchase.payments],
        "expenses": [{
            "id": e.id, "category": e.category, "description": e.description,
            "amount_original": float(e.amount_original), "currency": e.currency,
            "amount_ngn": float(e.amount_ngn), "funding_source": e.funding_source,
            "paid_at": e.paid_at.isoformat(),
            "service_from": e.service_from.isoformat() if e.service_from else None,
            "service_to": e.service_to.isoformat() if e.service_to else None,
            "is_estimate": bool(e.is_estimate), "actualizes_expense_id": e.actualizes_expense_id,
            "actual_expense_id": next((a.id for a in purchase.expenses if a.actualizes_expense_id == e.id), None),
        } for e in purchase.expenses],
        "events": [{
            "id": event.id, "event_type": event.event_type,
            "event_at": event.event_at.isoformat(), "details": event.details,
            "actor": event.actor_user.username if event.actor_user else None,
        } for event in sorted(purchase.events, key=lambda x: (x.event_at, x.id))],
        "receipts": [{
            "id": r.id, "purchase_item_id": r.purchase_item_id,
            "quantity_received": r.quantity_received, "quantity_damaged": r.quantity_damaged,
            "quantity_sale_ready": r.quantity_sale_ready, "arrived_at": r.arrived_at.isoformat(),
            "warehouse_reference": r.warehouse_reference,
        } for r in purchase.receipts],
        "lots": [{
            "id": lot.id, "product_id": lot.product_id, "product_name": lot.product.name,
            "received_quantity": lot.received_quantity, "remaining_quantity": lot.remaining_quantity,
            "sale_ready_at": lot.sale_ready_at.isoformat(), "unit_cost": float(lot.unit_cost),
            "shipping_method": lot.purchase_item.shipping_method,
            "shipping_cost": float(lot.shipping_cost_total or 0),
            "capital_cost": float(lot.capital_cost_total), "storage_cost": float(lot.storage_cost_total),
            "landed_cost": float(lot.landed_cost_total),
            "target_margin_percent": float(lot.product.target_margin_percent) if lot.product.target_margin_percent is not None else None,
            "suggested_selling_price": (
                float((lot.unit_cost / (Decimal("1") - Decimal(lot.product.target_margin_percent) / Decimal("100"))).quantize(CENT))
                if lot.product.target_margin_percent is not None and Decimal(lot.product.target_margin_percent) < Decimal("100")
                else (
                    float((lot.unit_cost * (Decimal("1") + Decimal(lot.product.markup_percent or 0) / Decimal("100"))).quantize(CENT))
                    if Decimal(lot.product.markup_percent or 0) > ZERO else None
                )
            ),
        } for lot in lots],
        "created_at": purchase.created_at.isoformat(), "updated_at": purchase.updated_at.isoformat(),
    }

def inventory_lots_json(lots):
    return [{
        "id": lot.id, "product_id": lot.product_id, "product_name": lot.product.name,
        "purchase_id": lot.purchase_id, "purchase_reference": lot.purchase.reference,
        "received_quantity": lot.received_quantity, "remaining_quantity": lot.remaining_quantity,
        "received_at": lot.received_at.isoformat(), "sale_ready_at": lot.sale_ready_at.isoformat(),
        "shipping_method": lot.purchase_item.shipping_method,
        "shipping_rate": float(lot.purchase_item.shipping_rate or 0),
        "shipping_cost_total": float(lot.shipping_cost_total or 0),
        "supplier_cost_total": float(lot.supplier_cost_total),
        "shipping_cost_total": float(lot.shipping_cost_total or 0),
        "allocated_expense_total": float(lot.allocated_expense_total),
        "capital_cost_total": float(lot.capital_cost_total),
        "storage_cost_total": float(lot.storage_cost_total),
        "landed_cost_total": float(lot.landed_cost_total), "unit_cost": float(lot.unit_cost),
        "target_margin_percent": float(lot.product.target_margin_percent) if lot.product.target_margin_percent is not None else None,
        "suggested_selling_price": float(
            (lot.unit_cost / (Decimal("1") - Decimal(lot.product.target_margin_percent) / Decimal("100"))).quantize(CENT)
        ) if lot.product.target_margin_percent is not None and Decimal(lot.product.target_margin_percent) < Decimal("100") else None,
    } for lot in lots]
