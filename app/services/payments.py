"""Pay Small Small business rules and per-batch customer reminders."""
from collections import defaultdict
from datetime import datetime, timedelta
from decimal import Decimal
from urllib.parse import quote
from app.models import ShipmentBatch
from app.services.notifications import whatsapp_number, NotificationError


PAYMENT_REMINDER_DAYS = 35


class PaymentError(ValueError):
    pass


def _paid(sale):
    # Voided ledger entries remain auditable but are not received payments.
    return sum((p.amount or Decimal("0")) for p in sale.payments if not getattr(p, "voided_at", None))


def _balance(sale):
    return max(Decimal("0"), Decimal(str(sale.subtotal_amount or 0)) - _paid(sale))


def _pieces(sale):
    return sum(int(item.qty or 0) for item in sale.items)


def build_batch_payment_reminders(batch, now=None):
    now = now or datetime.utcnow()
    if not batch or batch.status != ShipmentBatch.STATUS_IN_TRANSIT:
        raise PaymentError("Payment reminders are available only while the shipment is in transit.")
    if not batch.created_at or now < batch.created_at + timedelta(days=PAYMENT_REMINDER_DAYS):
        raise PaymentError("Payment reminders become available 35 days after the batch was created.")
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
        def sale_estimate(sale):
            if batch.is_air and getattr(batch, "transport_mode", "air") == "air_express":
                # The sale-time Air estimate is Normal Air. Rebuild the
                # reminder estimate with Express pricing to avoid showing
                # customers a misleadingly low figure.
                from app.services.rates import get_air_rate_for_month, get_rate_per_kg
                from app.services.sales import shipping_cost_for_items
                express_rate = get_air_rate_for_month(now.date(), rate_type="express")
                if express_rate is not None:
                    return shipping_cost_for_items(
                        sale.items, "air", express_rate, get_rate_per_kg()
                    )
            mode_estimate = (
                sale.estimated_shipping_air if batch.is_air
                else sale.estimated_shipping_sea
            )
            if mode_estimate is None:
                mode_estimate = sale.estimated_shipping_cost
            return Decimal(str(mode_estimate or 0))

        estimate = sum((sale_estimate(s) for s in sales), Decimal("0"))
        discount_estimate = Decimal("0")
        for sale in sales:
            for item in sale.items:
                if not getattr(item, "shared_space_eligible", False) or getattr(item, "shared_space_discount_percent", None) is None:
                    continue
                line_estimate = getattr(item, "line_shipping_estimate", None) or Decimal("0")
                if batch.is_air:
                    from app.services.rates import get_air_rate_for_month, get_rate_per_kg
                    from app.services.sales import line_shipping_cost, item_volumetric_kg, item_weight_kg
                    air_rate = get_air_rate_for_month(
                        now.date(),
                        rate_type=("express" if getattr(batch, "transport_mode", "air") == "air_express" else "normal"),
                    )
                    if air_rate is None:
                        continue
                    line_estimate = line_shipping_cost("air", item.line_cbm, item_volumetric_kg(item), item_weight_kg(item), air_rate, get_rate_per_kg())
                from app.services.rates import get_rate_per_kg
                from app.services.sales import item_weight_kg
                volume_charge = max(Decimal("0"), line_estimate - (item_weight_kg(item) * get_rate_per_kg()))
                discount_estimate += volume_charge * Decimal(str(getattr(item, "shared_space_discount_percent", 0))) / Decimal("100")
        outstanding = sum((_balance(s) for s in sales), Decimal("0"))
        pieces = sum((_pieces(s) for s in sales), 0)
        orders = "\n".join(f"• {s.order_id or '#'+str(s.id)} — {', '.join((i.product.name if i.product else 'Product') + (' x'+str(i.qty) if i.qty > 1 else '') for i in s.items)}" for s in sales)
        message = (f"Hello {name},\n\nA quick update: your shipment is still in transit. "
                   f"Please prepare for its arrival.\n\nOrders:\n{orders}\n\n"
                   f"Outstanding product balance: NGN {outstanding:,.2f}\n"
                   f"Estimated shipping before possible discount: NGN {estimate:,.2f}.\n"
                   + (f"Possible shared-space discount: NGN {discount_estimate:,.2f}; estimated shipping after discount: NGN {max(Decimal('0'), estimate - discount_estimate):,.2f}. Final discount is confirmed at arrival.\n\n" if discount_estimate > 0 else "Shipping is separate from product payment.\n\n")
                   + f"After arrival, you will have 5 days to pay shipping. From day 6, demurrage is NGN 150 per piece per day "
                   f"(currently {pieces} piece(s): NGN {pieces * 150:,} per day).\n"
                   f"Please use {raw_phone} as your payment narration.\n\nThank you.")
        notices.append({"phone": phone, "customer_name": name, "sale_ids": [s.id for s in sales],
                        "piece_count": pieces, "product_outstanding": float(outstanding),
                        "estimated_shipping": float(estimate), "estimated_shipping_discount": float(discount_estimate), "estimated_shipping_after_discount": float(max(Decimal("0"), estimate - discount_estimate)), "daily_demurrage": pieces * 150,
                        "message": message, "whatsapp_url": f"https://wa.me/{phone}?text={quote(message)}"})
    return notices
