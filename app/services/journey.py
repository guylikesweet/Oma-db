"""
Order journey — the customer-facing stages an order moves through.

Preordered goods (shipped in from China):
  confirmed -> fulfilled -> CN domestic transit -> consolidation ->
  cross-border transit (on sea / in the air, by the batch) ->
  awaiting clearance -> packing -> NG domestic transit -> delivered | returned

Stocked goods (already in Nigeria) skip the China and shipping stages:
  confirmed -> packing -> NG domestic transit -> delivered | returned

Most stages are WORKED OUT from real records, so they can never drift from
what actually happened:
  cross-border transit  = the sale is in a shipment batch
  awaiting clearance    = that batch has arrived
  packing               = shipping settled, or a delivery has been created
  NG domestic transit   = its delivery is out for delivery
  delivered / returned  = its delivery was delivered / returned
Only the early stages happen outside the app, so they are set by hand, in
bulk: fulfilled, CN domestic transit, consolidation (and packing for stocked
goods). Those are kept as SaleJourneyEvent rows.
"""
from datetime import datetime

from app import db
from app.models import Delivery, SaleJourneyEvent, ShipmentBatch

STAGE_INFO = {
    "confirmed": ("Confirmed", "Your order has been recorded.", "Your order is confirmed."),
    "fulfilled": ("Fulfilled", "Your order is packed and ready to be transported to the shipping warehouse.", "Your order is fulfilled and ready for transport."),
    "cn_transit": ("CN domestic transit", "Your goods are on the move to the shipping warehouse.", "Your order is in transit through China."),
    "consolidation": ("Consolidation", "Your order is being packed to be shipped.", "Your order is being consolidated for international shipping."),
    "cross_border": ("Cross-border transit", "Your goods are on their way to Nigeria.", "Your order is in cross-border transit."),
    "awaiting_clearance": ("Awaiting customs clearance", "Your goods have arrived in the country and are pending shipping cost.", "Your order is awaiting customs clearance."),
    "packing": ("Packing", "Your order is being prepared for delivery.", "Your order is being prepared for delivery."),
    "ng_transit": ("Out for delivery", "Your order is out for delivery.", "Your order is out for delivery."),
    "delivered": ("Delivered", "Your order has been delivered and signed for.", "Your order has been delivered."),
    "return_in_progress": ("Return in Progress", "Your parcel is being returned to the handler.", "Your return is in progress."),
    "returned": ("Returned", "Your order was rejected and has been returned.", "Your order has been returned."),
}

# Public ordered list of all journey stages, used by dashboard/reporting code.
STAGES = tuple(STAGE_INFO.keys())

PREORDER_FLOW = [
    "confirmed", "fulfilled", "cn_transit", "consolidation", "cross_border",
    "awaiting_clearance", "packing", "ng_transit", "delivered", "return_in_progress", "returned",
]
STOCK_FLOW = ["confirmed", "packing", "ng_transit", "delivered", "return_in_progress", "returned"]

# Stages that are set by hand, per kind of sale.
MANUAL_STAGES = {
    "preorder": ("fulfilled", "cn_transit", "consolidation"),
    "stock": ("packing",),
}


class JourneyError(ValueError):
    pass


def stage_label(key):
    return STAGE_INFO[key][0]


def flow_for(sale):
    return STOCK_FLOW if sale.is_stock_sale else PREORDER_FLOW


def manual_stages_for(sale):
    # Once a preorder is assigned to a departed batch, the batch record owns
    # all later shipping milestones. Earlier China milestones are no longer
    # valid manual choices.
    if not sale.is_stock_sale and sale.batch is not None:
        return ()
    return MANUAL_STAGES["stock" if sale.is_stock_sale else "preorder"]
