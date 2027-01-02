"""Pay Small Small business rules and per-batch customer reminders."""
from collections import defaultdict
from datetime import datetime, timedelta
from decimal import Decimal
from urllib.parse import quote
from app.models import ShipmentBatch
from app.services.notifications import whatsapp_number, NotificationError


class PaymentError(ValueError):
    pass


def _paid(sale):
    # Voided ledger entries remain auditable but are not received payments.
    return sum((p.amount or Decimal("0")) for p in sale.payments if not getattr(p, "voided_at", None))


def _balance(sale):
    return max(Decimal("0"), Decimal(str(sale.subtotal_amount or 0)) - _paid(sale))


def _pieces(sale):
    return sum(int(item.qty or 0) for item in sale.items)


def batch_reminder_delay_days(batch):
    """Return the customer-preorder reminder delay for the batch's transport mode."""
    mode = getattr(batch, "transport_mode", None)
    if mode == ShipmentBatch.MODE_AIR_EXPRESS:
        return 5
    if mode == ShipmentBatch.MODE_AIR or (mode is None and getattr(batch, "is_air", False)):
        return 10
    return 45


def batch_has_customer_preorders(batch):
    """Stock intake alone never creates customer reminder/arrival notifications."""
    return bool(batch and any(
        not sale.is_stock_sale and sale.order_status != "Cancelled"
        for sale in (batch.sales or [])
    ))


def batch_reminders_available_at(batch):
    if not batch or not batch.created_at or not batch_has_customer_preorders(batch):
        return None
    return batch.created_at + timedelta(days=batch_reminder_delay_days(batch))


def build_batch_payment_reminders(batch, now=None):
    now = now or datetime.utcnow()
    if not batch or batch.status != ShipmentBatch.STATUS_IN_TRANSIT:
        raise PaymentError("Payment reminders are available only while the shipment is in transit.")
    if not batch_has_customer_preorders(batch):
        raise PaymentError("This stock-only shipment has no customer preorders to remind.")
    available_at = batch_reminders_available_at(batch)
    delay_days = batch_reminder_delay_days(batch)
    if not available_at or now < available_at:
        raise PaymentError(
            f"{batch.mode_label if hasattr(batch, 'mode_label') else 'Shipment'} payment reminders become available {delay_days} days after the batch was created."
        )
    groups = defaultdict(list)
    for sale in batch.sales:
        if sale.is_stock_sale or sale.order_status == "Cancelled":
            continue
        try:
            phone = whatsapp_number(sale.customer_phone)
        except NotificationError:
            continue
        groups[phone].append(sale)
    notices = []
    for phone, sales in groups.items():
        sales.sort(key=lambda s: s.id)
        name = next(((s.customer_name or "").strip() for s in sales if (s.customer_name or "").strip()), "Customer")
        raw_phone = next(((s.customer_phone or "").strip() for s in sales if (s.customer_phone or "").strip()), phone)
        from app.services.rates import get_air_rate_for_month
        from app.services.sales import item_weight_kg
        express_rate = None
        if batch.is_air and getattr(batch, "transport_mode", "air") == "air_express":
            express_rate = get_air_rate_for_month(now.date(), rate_type="express")
            if express_rate is None:
                raise PaymentError("No Express Air rate is available for this reminder period.")

        def estimate_components(sale):
            if batch.is_air and getattr(batch, "transport_mode", "air") == "air_express":
                volume = sum((item_weight_kg(item) or Decimal("0")) * express_rate for item in sale.items)
                weight = Decimal("0")
            elif batch.is_air:
                volume = getattr(sale, "estimated_shipping_air_volume", None)
                weight = getattr(sale, "estimated_shipping_air_weight", None)
            else:
                volume = getattr(sale, "estimated_shipping_sea_volume", None)
                weight = getattr(sale, "estimated_shipping_sea_weight", None)
            if volume is not None and weight is not None:
                volume, weight = Decimal(str(volume)), Decimal(str(weight))
                return volume, weight, volume + weight
            legacy = sale.estimated_shipping_air if batch.is_air else sale.estimated_shipping_sea
            if legacy is None:
                legacy = sale.estimated_shipping_cost
            return None, None, Decimal(str(legacy or 0))

        components = [estimate_components(sale) for sale in sales]
        estimate = sum((part[2] for part in components), Decimal("0"))
        component_breakdown_available = all(part[0] is not None and part[1] is not None for part in components)
        estimate_volume = sum((part[0] or Decimal("0") for part in components), Decimal("0")) if component_breakdown_available else None
        estimate_weight = sum((part[1] or Decimal("0") for part in components), Decimal("0")) if component_breakdown_available else None

        discount_estimate = Decimal("0")
        for sale in sales:
            for item in sale.items:
                if batch.is_air:
                    # Shared-space reductions apply only to Sea CBM freight.
                    continue
                if not getattr(item, "shared_space_eligible", False) or getattr(item, "shared_space_discount_percent", None) is None:
                    continue
                volume_charge = getattr(item, "line_shipping_volume_estimate_sea", None)
                if volume_charge is None:
                    continue
                discount_estimate += (
                    Decimal(str(volume_charge))
                    * Decimal(str(item.shared_space_discount_percent))
                    / Decimal("100")
                ).quantize(Decimal("0.01"))
        outstanding = sum((_balance(s) for s in sales), Decimal("0"))
        pieces = sum((_pieces(s) for s in sales), 0)
        orders = "\n".join(f"• {s.order_id or '#'+str(s.id)} — {', '.join((i.product.name if i.product else 'Product') + (' x'+str(i.qty) if i.qty > 1 else '') for i in s.items)}" for s in sales)
        if component_breakdown_available:
            if batch.is_air:
                component_text = f"True-weight Air freight: NGN {estimate_volume:,.2f}\n"
            else:
                component_text = (
                    f"CBM freight: NGN {estimate_volume:,.2f}\n"
                    f"Sea packing: NGN {estimate_weight:,.2f}\n"
                )
        else:
            component_text = ""
        message = (f"Hello {name},\n\nA quick update: your shipment is still in transit. "
                   f"Please prepare for its arrival.\n\nOrders:\n{orders}\n\n"
                   f"Outstanding product balance: NGN {outstanding:,.2f}\n"
                   f"{component_text}"
                   f"Estimated shipping before possible discount: NGN {estimate:,.2f}.\n"
                   + (f"Possible shared-space discount: NGN {discount_estimate:,.2f}; estimated shipping after discount: NGN {max(Decimal('0'), estimate - discount_estimate):,.2f}. This discount applies only to Sea CBM freight; Sea packing and all Air freight are not discounted. Final discount is confirmed at arrival.\n\n" if discount_estimate > 0 else "Shipping is separate from product payment.\n\n")
                   + f"After arrival, you will have 5 days to pay shipping. From day 6, demurrage is NGN 150 per piece per day "
                   f"(currently {pieces} piece(s): NGN {pieces * 150:,} per day).\n"
                   f"Please use {raw_phone} as your payment narration.\n\nThank you.")
        notices.append({"phone": phone, "customer_name": name, "sale_ids": [s.id for s in sales],
                        "piece_count": pieces, "product_outstanding": float(outstanding),
                        "estimated_shipping": float(estimate),
                        "transport_mode": getattr(batch, "transport_mode", "sea"),
                        "estimated_shipping_volume": float(estimate_volume) if estimate_volume is not None else None,
                        "estimated_shipping_weight": float(estimate_weight) if estimate_weight is not None else None,
                        "estimated_shipping_discount": float(discount_estimate), "estimated_shipping_after_discount": float(max(Decimal("0"), estimate - discount_estimate)), "daily_demurrage": pieces * 150,
                        "message": message, "whatsapp_url": f"https://wa.me/{phone}?text={quote(message)}"})
    return notices
