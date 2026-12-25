"""
Delivery logic — Stage 7, eligibility reworked in Stage 8.

A preorder becomes eligible once its OWN shipping payment is settled;
stock sales are eligible without inbound shipping settlement. Any eligible
sales can be combined into an optional last-mile delivery run, including
mixed preorder/stock sales and sales from different inbound batches.
Suggestions are based on shared phone, name, city or state; consolidation
always requires the handler's explicit choice.
"""
from datetime import datetime
from collections import defaultdict

from sqlalchemy import or_

from app import db
from app.models import Sale, Delivery, DeliveryParcel, DeliveryParcelStatusEvent, DeliveryStatusEvent
from app.services.audit import record_audit


class DeliveryValidationError(ValueError):
    pass


# ---------------------------------------------------------------------------
# Matching helpers. Consolidation is always optional — these only decide what
# gets SUGGESTED, and what the stored consolidation_type is labelled as.
# Precedence when several attributes match: phone > name > city > state.
# ---------------------------------------------------------------------------
CONSOLIDATION_ATTRS = ("phone", "name", "city", "state")
CONSOLIDATION_LABELS = {
    "phone": "Same phone number",
    "name": "Same customer name",
    "city": "Same city",
    "state": "Same state",
}


def _norm_text(value):
    return " ".join((value or "").split()).lower()


def _norm_phone(value):
    """Digits only, last 10 — so 0801 234 5678, +234 801 234 5678 and
    2348012345678 all count as the same number."""
    digits = "".join(ch for ch in (value or "") if ch.isdigit())
    return digits[-10:] if len(digits) >= 10 else digits


def _attr_key(sale, attr):
    if attr == "phone":
        return _norm_phone(sale.customer_phone)
    if attr == "name":
        return _norm_text(sale.customer_name)
    if attr == "city":
        return _norm_text(sale.customer_city)
    if attr == "state":
        return _norm_text(sale.customer_state)
    return ""


def shared_attributes(sales):
    """Which of phone/name/city/state are identical (and non-empty) across ALL given sales."""
    shared = []
    for attr in CONSOLIDATION_ATTRS:
        keys = {_attr_key(sale, attr) for sale in sales}
        if len(keys) == 1 and "" not in keys:
            shared.append(attr)
    return shared


def consolidation_type_for(sales):
    """'phone' / 'name' / 'city' / 'state' for the strongest shared attribute; None for a single sale."""
    if len(sales) < 2:
        return None
    shared = shared_attributes(sales)
    return shared[0] if shared else None


def find_consolidation_groups(sales=None):
    """
    Suggested delivery runs: for each of phone/name/city/state, groups of 2+
    independently ready sales. Incoming shipment batch and sale type are
    deliberately irrelevant to last-mile delivery grouping.
    """
    ready = sales if sales is not None else get_ready_for_delivery_sales()
    groups = []
    for attr in CONSOLIDATION_ATTRS:
        buckets = defaultdict(list)
        for sale in ready:
            key = _attr_key(sale, attr)
            if key:
                buckets[key].append(sale)
        for matched in buckets.values():
            if len(matched) > 1:
                display = {
                    "phone": matched[0].customer_phone,
                    "name": matched[0].customer_name,
                    "city": matched[0].customer_city,
                    "state": matched[0].customer_state,
                }[attr]
                groups.append({
                    "type": attr,
                    "label": CONSOLIDATION_LABELS[attr],
                    "value": (display or "").strip(),
                    "sale_ids": [sale.id for sale in matched],
                })
    return groups


def check_consolidation(sales):
    """
    Validates that the chosen sales may share one delivery run and returns
    the strongest shared matching attribute. Shipment batch and sale type
    do not constrain last-mile delivery grouping.
    """
    if len(sales) < 2:
        return None
    attr = consolidation_type_for(sales)
    if attr is None:
        raise DeliveryValidationError(
            "These sales don't share a phone number, name, city or state, so they "
            "can't go in the same delivery run. Create separate deliveries instead."
        )
    return attr


def get_ready_for_delivery_sales():
    """Sales whose OWN shipping payment has been settled, not cancelled, not yet in a delivery."""
    return (
        Sale.query.filter(
            or_(Sale.shipping_payment_settled.is_(True), Sale.sale_type == "stock"),
            Sale.delivery_id.is_(None),
            Sale.order_status != "Cancelled",
        )
        .order_by(Sale.customer_state, Sale.customer_phone)
        .all()
    )


def find_phone_matches():
    """Groups ready-for-delivery sales by customer_phone where 2+ sales share it."""
    ready = get_ready_for_delivery_sales()
    by_phone = defaultdict(list)
    for sale in ready:
        if sale.customer_phone:
            by_phone[sale.customer_phone].append(sale)
    return {phone: sales for phone, sales in by_phone.items() if len(sales) > 1}


def find_name_matches():
    """Groups ready-for-delivery sales by customer_name (case/space-insensitive) where 2+ share it."""
    ready = get_ready_for_delivery_sales()
    by_name = defaultdict(list)
    for sale in ready:
        if sale.customer_name:
            key = sale.customer_name.strip().lower()
            by_name[key].append(sale)
    return {
        sales[0].customer_name: sales
        for sales in by_name.values()
        if len(sales) > 1
    }


def create_delivery(sale_ids, method, consolidation_type=None, delivery_address=None, notes=None, user_id=None):
    """
    sale_ids: list of Sale ids to include in this delivery (1 = single, 2+ = consolidated).
    consolidation_type: ignored — it is now worked out from what the sales actually share
    (phone / name / city / state); kept in the signature so existing callers still work.
    """
    if not sale_ids:
        raise DeliveryValidationError("Select at least one sale for this delivery.")
    if not method or not method.strip():
        raise DeliveryValidationError("Delivery method is required.")

    sales = Sale.query.filter(Sale.id.in_(sale_ids)).all()
    if len(sales) != len(sale_ids):
        raise DeliveryValidationError("One or more selected sales could not be found.")

    for sale in sales:
        if sale.delivery_id is not None:
            raise DeliveryValidationError(f"Sale #{sale.id} is already assigned to a delivery.")
        if not sale.ready_for_delivery:
            raise DeliveryValidationError(
                f"Sale #{sale.id} isn't ready for delivery yet — its shipping payment hasn't been settled."
            )

    detected_type = check_consolidation(sales)

    delivery = Delivery(
        method=method.strip(),
        status=Delivery.STATUS_PENDING,
        is_consolidated=len(sales) > 1,
        consolidation_type=detected_type,
        delivery_address=delivery_address or sales[0].customer_address,
        notes=notes,
    )
    db.session.add(delivery)
    db.session.flush()
    db.session.add(DeliveryStatusEvent(
        delivery_id=delivery.id,
        from_status=None,
        to_status=Delivery.STATUS_PENDING,
        note="Delivery created",
        changed_by_user_id=user_id,
    ))

    parcel_groups = {}
    for sale in sales:
        raw_digits = "".join(ch for ch in str(sale.customer_phone or "") if ch.isdigit())
        digits = raw_digits[-10:] if len(raw_digits) >= 10 else ""
        name = " ".join((sale.customer_name or "").split()).lower()
        address = " ".join((sale.customer_address or "").split()).lower()
        key = ("phone", digits) if digits else ("identity", (name, address)) if (name and address) else ("sale", sale.id)
        parcel_groups.setdefault(key, []).append(sale)
    for group in parcel_groups.values():
        first = group[0]
        parcel = DeliveryParcel(
            delivery_id=delivery.id,
            customer_name=first.customer_name,
            customer_phone=first.customer_phone,
            customer_sale_phone_snapshot=first.customer_phone,
            delivery_address=first.customer_address or delivery.delivery_address,
            status=DeliveryParcel.STATUS_PENDING,
        )
        parcel.sales.extend(group)
        db.session.add(parcel)
        db.session.flush()
        db.session.add(DeliveryParcelStatusEvent(
            parcel_id=parcel.id, from_status=None, to_status=DeliveryParcel.STATUS_PENDING,
            note="Parcel created", changed_by_user_id=user_id,
        ))
        for sale in group:
            sale.delivery_id = delivery.id

    record_audit(
        "delivery.create",
        target_type="delivery",
        target_id=delivery.id,
        details={"sale_ids": [sale.id for sale in sales], "method": method.strip()},
    )
    db.session.commit()
    return delivery


def update_delivery_status(delivery_id, new_status, user_id=None, note=None):
    delivery = Delivery.query.get(delivery_id)
    if not delivery:
        raise DeliveryValidationError("Delivery not found.")

    valid_statuses = {
        Delivery.STATUS_PENDING, Delivery.STATUS_OUT_FOR_DELIVERY,
        Delivery.STATUS_DELIVERED, Delivery.STATUS_RETURNED,
    }
    if new_status not in valid_statuses:
        raise DeliveryValidationError(f"Invalid delivery status '{new_status}'.")

    if delivery.parcels:
        raise DeliveryValidationError("This is a delivery run. Update each customer parcel independently in OmaSales.")

    old_status = delivery.status
    if new_status == Delivery.STATUS_OUT_FOR_DELIVERY:
        if old_status != Delivery.STATUS_PENDING:
            raise DeliveryValidationError("Only a pending parcel can be dispatched.")
        if not delivery.package_weight_kg or delivery.package_weight_kg <= 0 or not str(delivery.package_dimensions or "").strip():
            raise DeliveryValidationError("Enter the actual packed weight and dimensions before dispatch.")
        if not delivery.opened_photo_data or not delivery.sealed_photo_data or not delivery.collage_photo_data:
            raise DeliveryValidationError("Upload both opened and sealed parcel photographs before dispatch.")
        if not delivery.customer_contact_phone or not delivery.customer_phone_confirmed:
            raise DeliveryValidationError("Confirm the customer's delivery phone number before dispatch.")
        if delivery.sales:
            latest_phone = "".join(ch for ch in str(delivery.sales[0].customer_phone or "") if ch.isdigit())[-10:]
            saved_phone = "".join(ch for ch in str(delivery.customer_sale_phone_snapshot or "") if ch.isdigit())[-10:]
            if latest_phone and latest_phone != saved_phone:
                raise DeliveryValidationError("The sale's contact number changed. Confirm the updated sale number again.")
        if not delivery.expected_delivery_at and not delivery.route_duration_minutes:
            raise DeliveryValidationError("Enter an estimated delivery time before dispatch.")
        if delivery.delivery_type not in {"interstate_transport", "intra_city_public_transport", "courier"}:
            raise DeliveryValidationError("Choose a delivery method before dispatch.")
        if delivery.delivery_type == "interstate_transport" and delivery.route_type != "interstate":
            raise DeliveryValidationError("Interstate transport requires an interstate destination.")
        if delivery.delivery_type == "intra_city_public_transport" and delivery.route_type != "intra_city":
            raise DeliveryValidationError("Public transport is only for another location within the handler's city.")
        if delivery.delivery_type == "courier":
            if not delivery.logistics_company_id or not delivery.logistics_company or not delivery.logistics_company.is_active:
                raise DeliveryValidationError("Select an active logistics company before courier dispatch.")
            if not delivery.courier_tracking_number or delivery.courier_estimated_charge is None:
                raise DeliveryValidationError("Save the courier tracking number and weight/dimension quote before dispatch.")
    elif new_status == Delivery.STATUS_DELIVERED:
        if old_status != Delivery.STATUS_OUT_FOR_DELIVERY:
            raise DeliveryValidationError("A parcel must be out for delivery before it can be marked delivered.")
        if not str(delivery.recipient_name or "").strip() or not str(delivery.proof_reference or "").strip():
            raise DeliveryValidationError("Recipient name and proof-of-delivery reference are required.")
    elif new_status == Delivery.STATUS_RETURNED:
        if old_status != Delivery.STATUS_OUT_FOR_DELIVERY:
            raise DeliveryValidationError("Only a dispatched parcel can be marked returned.")
        if not str(note or "").strip():
            raise DeliveryValidationError("Enter a reason for the failed delivery or return.")

    delivery.status = new_status
    now = datetime.utcnow()
    if new_status == Delivery.STATUS_OUT_FOR_DELIVERY:
        if not delivery.shipped_at:
            delivery.shipped_at = now
        for sale in delivery.sales:
            sale.order_status = "Shipped"
    if new_status == Delivery.STATUS_DELIVERED:
        delivery.delivered_at = now
        for sale in delivery.sales:
            sale.order_status = "Delivered"
    if new_status == Delivery.STATUS_RETURNED:
        delivery.returned_at = now
        from app.services.profit_allocations import reverse_sale_allocation
        for sale in delivery.sales:
            reverse_sale_allocation(sale, "returned")
            if sale.order_status == "Delivered":
                sale.order_status = "Shipped"
    if old_status != new_status:
        db.session.add(DeliveryStatusEvent(
            delivery_id=delivery.id,
            from_status=old_status,
            to_status=new_status,
            changed_by_user_id=user_id,
            note=(str(note).strip()[:500] if note else None),
            created_at=now,
        ))

    record_audit(
        "delivery.status",
        target_type="delivery",
        target_id=delivery.id,
        details={"from": old_status, "to": new_status, "sale_ids": [sale.id for sale in delivery.sales]},
    )
    db.session.commit()
    return delivery
