"""
Sales business logic. Sale-item unit_cost is a landed-cost snapshot used for COGS and profit.

At creation:
  sales.subtotal_amount        = SUM(unit_price * qty)
  sales.estimated_shipping_sea / _air = rough estimates, both kept because the method is only
                                   known once the sale is put in a batch:
                                     sea: sum over lines of (CBM x monthly sea rate + kg x packing rate)
                                     air: sum over lines of (true kg x monthly air rate)
                                   (recalculated for real at batch arrival, by the batch's method)
  sales.total_amount           = subtotal_amount (goods only; shipping added once the batch arrives)
"""
from decimal import Decimal, InvalidOperation
from datetime import date, timedelta
import random
import string

from app import db
from app.models import Sale, SaleItem, Product, StockLog, ShipmentBatch, InventoryLot, InventoryLotConsumption
from app.services.rates import get_rate_for_month, get_air_rate_for_month, get_rate_per_kg
from app.services.audit import record_audit
from app.services.stock_costing import refresh_product_inventory_cost

ORDER_ID_ALPHABET = string.ascii_uppercase + string.digits

SALE_TYPE_PREORDER = "preorder"
SALE_TYPE_STOCK = "stock"
ORDER_ID_PREFIX = {SALE_TYPE_PREORDER: "OMB-", SALE_TYPE_STOCK: "OMBSTK-"}


def generate_order_id(sale_type=SALE_TYPE_PREORDER):
    """OMB- (preorder) or OMBSTK- (stocked) + 6 random alphanumeric chars, checked for uniqueness."""
    prefix = ORDER_ID_PREFIX.get(sale_type, "OMB-")
    for _ in range(50):  # practically always succeeds on the first try
        candidate = prefix + "".join(random.choices(ORDER_ID_ALPHABET, k=6))
        if not Sale.query.filter_by(order_id=candidate).first():
            return candidate
    raise RuntimeError("Could not generate a unique order ID after 50 attempts.")


def shipping_cost_components(mode, line_cbm, line_volumetric_kg, line_kg, volume_rate, packing_rate):
    """Return (freight, packing). Air is true-kg freight only; Sea is CBM freight plus packing."""
    if mode in ShipmentBatch.AIR_MODES:
        return (line_kg or Decimal("0")) * volume_rate, Decimal("0")
    freight = (line_cbm or Decimal("0")) * volume_rate
    packing = (line_kg or Decimal("0")) * packing_rate
    return freight, packing


def line_shipping_cost(mode, line_cbm, line_volumetric_kg, line_kg, volume_rate, packing_rate):
    """One product line's complete shipping cost, using the shared component formula."""
    volume_part, weight_part = shipping_cost_components(
        mode, line_cbm, line_volumetric_kg, line_kg, volume_rate, packing_rate
    )
    return volume_part + weight_part


def sale_cogs(sale):
    """Return COGS from the immutable landed-cost snapshots on SaleItem rows."""
    return sum(
        (item.unit_cost or Decimal("0")) * (item.qty or 0)
        for item in sale.items
    )


def refresh_sale_profit(sale, shipping_cost=None):
    """Refresh the sale's net profit from sale-item landed-cost snapshots.

    If shipping_cost is omitted, use the sale's actual settled shipping when
    available; otherwise use the order-time estimate. Stock sales have no
    shipping cost.
    """
    cogs = sale_cogs(sale)
    if sale.is_stock_sale:
        shipping_income = Decimal("0")
        carrier_expense = Decimal("0")
    else:
        # Customer pays the discounted amount; carrier expense remains the
        # undiscounted amount. Oma bears the difference.
        shipping_income = (
            sale.actual_shipping_cost if sale.actual_shipping_cost is not None
            else (sale.estimated_shipping_cost or Decimal("0"))
        )
        if shipping_cost is not None:
            carrier_expense = Decimal(str(shipping_cost))
        elif sale.shipping_cost_before_discount is not None:
            carrier_expense = sale.shipping_cost_before_discount or Decimal("0")
        elif sale.actual_shipping_cost is not None:
            carrier_expense = sale.actual_shipping_cost or Decimal("0")
        else:
            carrier_expense = sale.estimated_shipping_cost or Decimal("0")

    sale.profit = (sale.subtotal_amount or Decimal("0")) + shipping_income - cogs - carrier_expense
    return sale.profit


def item_weight_kg(item):
    """A line's actual weight: the snapshot taken at sale time, or (older
    sales that predate it) the product's current weight x qty."""
    if item.line_weight_kg is not None:
        return item.line_weight_kg
    product_kg = item.actual_weight_kg_snapshot
    if product_kg is None:
        product_kg = item.product.actual_weight_kg if item.product else None
    return (product_kg or Decimal("0")) * (item.qty or 0)


def item_volumetric_kg(item):
    """Legacy volumetric-weight snapshot helper; inbound Air freight no longer uses it."""
    if item.line_volumetric_kg is not None:
        return item.line_volumetric_kg
    if item.length_cm_snapshot is not None and item.width_cm_snapshot is not None and item.height_cm_snapshot is not None:
        product_kg = item.length_cm_snapshot * item.width_cm_snapshot * item.height_cm_snapshot / Decimal("5000")
    else:
        product_kg = (item.product.volumetric_kg if item.product else None) or Decimal("0")
    return product_kg * (item.qty or 0)


def shared_space_discount_for_line(item, mode, volume_rate):
    """Shared-space reductions apply only to Sea CBM freight, never weight-based charges."""
    if mode in ShipmentBatch.AIR_MODES or not getattr(item, "shared_space_eligible", False):
        return Decimal("0")
    percent = Decimal(str(getattr(item, "shared_space_discount_percent", None) or 0))
    if percent <= 0:
        return Decimal("0")
    volume_charge = (item.line_cbm or Decimal("0")) * volume_rate
    return (max(Decimal("0"), volume_charge) * percent / Decimal("100")).quantize(Decimal("0.01"))


def shipping_cost_for_items(items, mode, volume_rate, packing_rate=None):
    """
    Shipping for a sale = each product line's cost calculated separately by
    line_shipping_cost(), then added up. Used for the estimates at order time
    and the actual cost at batch arrival, so they never drift apart.
    """
    if packing_rate is None:
        packing_rate = get_rate_per_kg()
    total = Decimal("0")
    for item in items:
        total += line_shipping_cost(
            mode, item.line_cbm, item_volumetric_kg(item), item_weight_kg(item),
            volume_rate, packing_rate,
        )
    return total


class SaleValidationError(Exception):
    """Raised for any problem that should stop sale creation (bad input, insufficient stock)."""


def create_sale(customer_name, customer_phone, customer_address, customer_state,
                 payment_status, notes, line_items, commit=True, sale_type=SALE_TYPE_PREORDER,
                 client_operation_id=None, customer_city=None):
    """
    line_items: list of dicts: {"product_id": int, "qty": int, "unit_price": Decimal, "variant_note": str (optional)}
    Returns the created Sale. Raises SaleValidationError on any problem — nothing
    is written to the database if validation fails (atomic).

    commit: pass False to leave the transaction open (flushed but not committed) so
    the caller can add more rows — e.g. a MobileOperation idempotency record — and
    commit everything together atomically. Defaults to True for existing callers
    that expect create_sale() to commit on its own.
    """
    if sale_type not in ORDER_ID_PREFIX:
        raise SaleValidationError("Invalid sale type.")
    is_stock = sale_type == SALE_TYPE_STOCK
    if not line_items:
        raise SaleValidationError("A sale needs at least one product line.")
    if payment_status not in VALID_PAYMENT_STATUSES:
        raise SaleValidationError("Invalid payment status.")

    products = {}
    requested = {}
    for line in line_items:
        qty = line.get('qty')
        if not isinstance(qty, int) or qty <= 0:
            raise SaleValidationError('Quantity must be greater than zero for every line.')
        product_id = line.get('product_id')
        if product_id is None:
            if is_stock:
                raise SaleValidationError('Custom items are only allowed on preorder sales.')
            if not str(line.get('custom_product_name') or '').strip():
                raise SaleValidationError('A custom preorder item needs a product name.')
            for key, label in [('custom_supplier_cost','supplier cost'),('unit_price','selling price'),('custom_length_cm','length'),('custom_width_cm','width'),('custom_height_cm','height'),('custom_actual_weight_kg','actual weight')]:
                try:
                    value = Decimal(str(line.get(key)))
                except (InvalidOperation, ValueError, TypeError):
                    raise SaleValidationError('Enter a valid ' + label + ' for every custom preorder item.')
                if value < 0 or (key != 'unit_price' and value <= 0):
                    raise SaleValidationError('The ' + label + ' must be greater than zero.')
            continue
        try:
            product_id = int(product_id)
        except (TypeError, ValueError):
            raise SaleValidationError('Invalid catalogue product.')
        line['product_id'] = product_id
        requested[product_id] = requested.get(product_id, 0) + qty
    for product_id in sorted(requested):
        query = Product.query.filter_by(id=product_id)
        if is_stock:
            query = query.with_for_update()
        product = query.first()
        if not product:
            raise SaleValidationError('Product id ' + str(product_id) + ' does not exist.')
        products[product_id] = product
    if is_stock:
        for product_id, total_qty in requested.items():
            product = products[product_id]
            if product.stock < total_qty:
                raise SaleValidationError('Not enough stock for ' + product.name + '.')

    # --- Everything validated. Now build the sale. ---
    sale = Sale(
        customer_name=customer_name,
        customer_phone=customer_phone,
        customer_address=customer_address,
        customer_city=(customer_city or "").strip() or None,
        customer_state=customer_state,
        payment_status=payment_status or "Paid",
        notes=notes,
        order_status="New",
        sale_type=sale_type,
        client_operation_id=client_operation_id or None,
    )
    sale.order_id = generate_order_id(sale_type)
    # Public tracking key is intentionally independent of the customer-facing order ID.
    # The database column is backfilled for legacy sales by the migration.
    import secrets
    sale.public_tracking_code = secrets.token_urlsafe(18)
    sale.sale_date = date.today()
    if not is_stock:
        sale.estimated_arrival_start = sale.sale_date + timedelta(days=60)
        sale.estimated_arrival_end = sale.sale_date + timedelta(days=70)
    db.session.add(sale)
    db.session.flush()  # assigns sale.id, needed for stock_log "Sale #<id>" reason

    subtotal = Decimal("0")
    # The method (sea/air) is only known once the sale is put in a batch, so
    # estimate both. The air figure is left out if no air rate has been set.
    sea_rate = None if is_stock else get_rate_for_month(date.today())
    air_rate = None if is_stock else get_air_rate_for_month(date.today())
    packing_rate = None if is_stock else get_rate_per_kg()
    estimated_sea = Decimal("0")
    estimated_air = Decimal("0")
    estimated_sea_volume = Decimal("0")
    estimated_sea_weight = Decimal("0")
    estimated_air_volume = Decimal("0")
    estimated_air_weight = Decimal("0")

    for line in line_items:
        product = products.get(line.get('product_id'))
        qty = line['qty']
        try:
            unit_price = Decimal(str(line['unit_price']))
        except (InvalidOperation, ValueError, TypeError):
            raise SaleValidationError('Every sale line needs a valid price.')
        if unit_price < 0:
            raise SaleValidationError('Sale prices cannot be negative.')
        if product is None:
            unit_cost = Decimal(str(line['custom_supplier_cost']))
            supplier_unit_cost = unit_cost
            length = Decimal(str(line['custom_length_cm']))
            width = Decimal(str(line['custom_width_cm']))
            height = Decimal(str(line['custom_height_cm']))
            actual_weight = Decimal(str(line['custom_actual_weight_kg']))
            line_cbm = length * width * height / Decimal('1000000') * qty
            line_volumetric_kg = length * width * height / Decimal('5000') * qty
            line_weight_kg = actual_weight * qty
            item_name = str(line['custom_product_name']).strip()
            item_description = str(line.get('custom_product_description') or '').strip() or None
        else:
            unit_cost = product.cost or Decimal('0')
            supplier_unit_cost = product.supplier_cost or Decimal('0')
            length, width, height = product.length_cm, product.width_cm, product.height_cm
            actual_weight = product.actual_weight_kg
            line_cbm = (product.cbm or Decimal('0')) * qty
            line_volumetric_kg = (product.volumetric_kg or Decimal('0')) * qty
            line_weight_kg = (product.actual_weight_kg or Decimal('0')) * qty
            item_name = product.name
            item_description = None
        # Snapshot the packing component only. The CBM/air freight component
        # remains a separate arrival charge and is not part of the deposit.
        line_packing_cost = (
            line_weight_kg * packing_rate if packing_rate is not None else Decimal("0")
        )

        # Each product's own estimates; the sale's are the sums. (The line's
        # stored estimate is the sea one.)
        line_estimate = None
        line_estimate_air = None
        line_sea_volume = None
        line_sea_weight = None
        line_air_volume = None
        line_air_weight = None
        if not is_stock:
            line_sea_volume, line_sea_weight = shipping_cost_components(
                ShipmentBatch.MODE_SEA, line_cbm, line_volumetric_kg, line_weight_kg, sea_rate, packing_rate
            )
            line_estimate = line_sea_volume + line_sea_weight
            if air_rate is not None:
                line_air_volume, line_air_weight = shipping_cost_components(
                    ShipmentBatch.MODE_AIR, line_cbm, line_volumetric_kg, line_weight_kg, air_rate, packing_rate
                )
                line_estimate_air = line_air_volume + line_air_weight

        sale_item = SaleItem(
            sale_id=sale.id,
            product_id=product.id if product is not None else None,
            qty=qty,
            product_name_snapshot=item_name,
            product_description_snapshot=item_description,
            length_cm_snapshot=length,
            width_cm_snapshot=width,
            height_cm_snapshot=height,
            actual_weight_kg_snapshot=actual_weight,
            unit_cost=unit_cost,
            unit_price=unit_price,
            supplier_cost=supplier_unit_cost,
            packing_cost=line_packing_cost,
            line_cbm=line_cbm,
            line_volumetric_kg=line_volumetric_kg,
            line_weight_kg=line_weight_kg,
            line_shipping_estimate=line_estimate,
            line_shipping_volume_estimate_sea=line_sea_volume,
            line_shipping_volume_estimate_air=line_air_volume,
            line_shipping_weight_estimate=line_sea_weight,
            shared_space_eligible=bool(line.get("shared_space_eligible")) if not is_stock else False,
            variant_note=line.get("variant_note") or None,
        )
        db.session.add(sale_item)

        # Legacy opening stock has no purchase layer. Consume it first, then
        # consume recorded stock-purchase lots in FIFO order.
        if is_stock:
            lots = (
                InventoryLot.query.filter_by(product_id=product.id)
                .filter(InventoryLot.remaining_quantity > 0)
                .order_by(InventoryLot.sale_ready_at.asc(), InventoryLot.id.asc())
                .with_for_update().all()
            )
            layered_qty = sum(lot.remaining_quantity for lot in lots)
            legacy_qty = max(0, (product.stock or 0) - layered_qty)
            legacy_used = min(qty, legacy_qty)
            legacy_unit_cost = (
                Decimal(str(product.legacy_cost_snapshot))
                if product.legacy_cost_snapshot is not None
                else Decimal(str(product.cost or 0))
            )
            cost_total = Decimal(legacy_used) * legacy_unit_cost
            remaining_to_allocate = qty - legacy_used
            if remaining_to_allocate:
                db.session.flush()
                for lot in lots:
                    if remaining_to_allocate <= 0:
                        break
                    take = min(remaining_to_allocate, lot.remaining_quantity)
                    if take <= 0:
                        continue
                    lot.remaining_quantity -= take
                    cost_total += Decimal(take) * Decimal(str(lot.unit_cost or 0))
                    db.session.add(InventoryLotConsumption(
                        sale_item_id=sale_item.id,
                        inventory_lot_id=lot.id,
                        quantity=take,
                        unit_cost_snapshot=lot.unit_cost,
                    ))
                    remaining_to_allocate -= take
                if remaining_to_allocate:
                    raise SaleValidationError(
                        "Inventory lot quantities do not reconcile with available stock. Reconcile stock before selling."
                    )
            sale_item.unit_cost = (cost_total / Decimal(qty)).quantize(Decimal("0.01"))
            product.stock -= qty
            refresh_product_inventory_cost(product)
            db.session.add(StockLog(
                product_id=product.id, change_qty=-qty, reason=f"Sale {sale.order_id}"
            ))

        subtotal += unit_price * qty
        if line_estimate is not None:
            estimated_sea += line_estimate
            estimated_sea_volume += line_sea_volume or Decimal("0")
            estimated_sea_weight += line_sea_weight or Decimal("0")
        if line_estimate_air is not None:
            estimated_air += line_estimate_air
            estimated_air_volume += line_air_volume or Decimal("0")
            estimated_air_weight += line_air_weight or Decimal("0")

    sale.subtotal_amount = subtotal
    if is_stock:
        sale.estimated_shipping_cost = None  # no shipping on stocked sales; delivery is settled off record
    else:
        sale.estimated_shipping_cost = estimated_sea  # the older single figure = the sea estimate
        sale.estimated_shipping_sea = estimated_sea
        sale.estimated_shipping_air = estimated_air if air_rate is not None else None
        sale.estimated_shipping_sea_volume = estimated_sea_volume
        sale.estimated_shipping_sea_weight = estimated_sea_weight
        sale.estimated_shipping_air_volume = estimated_air_volume if air_rate is not None else None
        sale.estimated_shipping_air_weight = estimated_air_weight if air_rate is not None else None
    sale.total_amount = subtotal  # goods only; actual shipping added once the batch arrives
    # Store the first profit snapshot immediately. Preorders are refreshed with
    # actual shipping when their batch arrives; stock sales have no shipping cost.
    refresh_sale_profit(sale)

    record_audit(
        "sale.create",
        target_type="sale",
        target_id=sale.id,
        details={"order_id": sale.order_id, "sale_type": sale.sale_type},
    )

    if commit:
        db.session.commit()
    else:
        db.session.flush()  # sale.id and all rows above are usable, just not committed yet
    return sale


def update_sale_status(sale_id, new_status):
    """
    Handles New -> Packed -> Cancelled (and further transitions for Shipped/Delivered).
    Cancelling a sale that hasn't already been cancelled restocks every line item and logs it.
    """
    sale = (
        Sale.query
        .filter_by(id=sale_id)
        .with_for_update()
        .first()
    )
    if not sale:
        raise SaleValidationError("Sale not found.")

    valid_statuses = {"New", "Packed", "Shipped", "Delivered", "Cancelled"}
    if new_status not in valid_statuses:
        raise SaleValidationError(f"Invalid status '{new_status}'.")

    # Cancellation is terminal. A cancelled stock sale has already returned
    # its inventory; allowing it to become active again would create stock
    # without a corresponding sale deduction.
    if sale.order_status == "Cancelled" and new_status != "Cancelled":
        raise SaleValidationError("A cancelled sale cannot be reopened. Create a new sale instead.")

    if new_status == "Cancelled" and sale.order_status != "Cancelled" and sale.is_stock_sale:
        # Only stocked sales deducted stock, so only they restock.
        for item in sale.items:
            product = (
                Product.query
                .filter_by(id=item.product_id)
                .with_for_update()
                .first()
            )
            if product:
                consumptions = InventoryLotConsumption.query.filter_by(sale_item_id=item.id).all()
                for consumption in consumptions:
                    lot = InventoryLot.query.filter_by(id=consumption.inventory_lot_id).with_for_update().first()
                    if lot:
                        lot.remaining_quantity += consumption.quantity
                product.stock += item.qty
                refresh_product_inventory_cost(product)
                db.session.add(StockLog(
                    product_id=product.id, change_qty=item.qty, reason=f"Sale #{sale.id} Cancelled"
                ))

    if new_status == "Cancelled" and sale.order_status != "Cancelled":
        from app.services.profit_allocations import reverse_sale_allocation
        reverse_sale_allocation(sale, "cancelled")

    old_status = sale.order_status
    sale.order_status = new_status
    record_audit(
        "sale.status",
        target_type="sale",
        target_id=sale.id,
        details={"from": old_status, "to": new_status},
    )
    db.session.commit()
    return sale


VALID_PAYMENT_STATUSES = {"Paid", "Pending", "Pay Small Small", "Refunded"}


def update_sale_payment_status(sale_id, new_payment_status):
    """Marks a sale Paid / Pending / Refunded. This is independent of
    order_status (a sale can be Pending payment while already Packed, etc.)."""
    sale = Sale.query.get(sale_id)
    if not sale:
        raise SaleValidationError("Sale not found.")
    if new_payment_status not in VALID_PAYMENT_STATUSES:
        raise SaleValidationError(f"Invalid payment status '{new_payment_status}'.")
    if new_payment_status == "Refunded" and sale.payment_status != "Refunded":
        from app.services.profit_allocations import reverse_sale_allocation
        reverse_sale_allocation(sale, "refunded")

    old_status = sale.payment_status
    sale.payment_status = new_payment_status
    record_audit(
        "sale.payment_status",
        target_type="sale",
        target_id=sale.id,
        details={"from": old_status, "to": new_payment_status},
    )
    db.session.commit()
    return sale
