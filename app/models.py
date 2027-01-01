from datetime import datetime, date
from decimal import Decimal
from sqlalchemy import Computed, event, inspect as sa_inspect
from sqlalchemy.orm import Session, deferred
from flask_login import UserMixin
from app import db


# ---------------------------------------------------------------------------
# 1. USERS
# ---------------------------------------------------------------------------
class User(db.Model, UserMixin):
    __tablename__ = "users"

    ROLE_ADMIN = "admin"
    ROLE_STAFF = "staff"

    id = db.Column(db.Integer, primary_key=True)
    username = db.Column(db.String(50), unique=True, nullable=False)
    password_hash = db.Column(db.String(255), nullable=False)
    created_at = db.Column(db.DateTime, default=datetime.utcnow)
    # Used by the mobile app to authenticate against /api/*. Tokens are stored
    # as SHA-256 digests; the raw random token is only returned to the client.
    api_token = db.Column(db.String(64), unique=True, nullable=True)
    biometric_credential_hash = db.Column(db.String(255), nullable=True)
    api_last_activity_at = db.Column(db.DateTime, nullable=True)
    is_active = db.Column(db.Boolean, nullable=False, default=True, server_default="true")

    # "admin" can edit company settings, manage users, mark shipment batches
    # arrived, edit monthly shipping rates, and other sensitive actions.
    # Everyone else is "staff". is_primary_admin marks the very first account
    # ever created (the owner) — it can never be deleted, even by another
    # admin, though the primary admin can remove admins added after it.
    role = db.Column(db.String(20), nullable=False, default=ROLE_STAFF, server_default=ROLE_STAFF)
    is_primary_admin = db.Column(db.Boolean, nullable=False, default=False, server_default="false")
    # System accounts (such as Annie) can speak in chat but can never log in.
    is_system = db.Column(db.Boolean, nullable=False, default=False, server_default="false", index=True)

    # Small square avatar used in team chat and notifications. Full-size
    # profile images are never exposed by the API.
    profile_photo_data = db.Column(db.LargeBinary, nullable=True)
    profile_photo_mimetype = db.Column(db.String(50), nullable=True)
    profile_photo_updated_at = db.Column(db.DateTime, nullable=True)

    @property
    def is_admin(self):
        return self.role == self.ROLE_ADMIN

    def __repr__(self):
        return f"<User {self.username}>"


# ---------------------------------------------------------------------------
# 2. PRODUCTS
# ---------------------------------------------------------------------------
class Product(db.Model):
    __tablename__ = "products"

    id = db.Column(db.Integer, primary_key=True)
    name = db.Column(db.String(255), nullable=False)
    sku = db.Column(db.String(128), unique=True)
    barcode = db.Column(db.String(128), unique=True, nullable=True, index=True)
    # Optional catalogue photo; upload layers cap media size and type.
    image_data = deferred(db.Column(db.LargeBinary, nullable=True))
    image_mimetype = db.Column(db.String(50), nullable=True)
    image_filename = db.Column(db.String(255), nullable=True)
    image_updated_at = db.Column(db.DateTime, nullable=True)
    # Precomputed 768px JPEG thumbnail for low-bandwidth app downloads.
    thumbnail_data = deferred(db.Column(db.LargeBinary, nullable=True))
    thumbnail_image_updated_at = db.Column(db.DateTime, nullable=True)

    # cost is the current landed/true inventory cost used for COGS.
    cost = db.Column(db.Numeric(12, 2), default=0.00)
    supplier_cost = db.Column(db.Numeric(12, 2), default=0.00)
    inbound_shipping_cost = db.Column(db.Numeric(12, 2), default=0.00)
    # Stable baseline costs for legacy stock not represented by InventoryLot rows.
    # These prevent weighted catalogue costing from recursively averaging its own prior result.
    legacy_cost_snapshot = db.Column(db.Numeric(12, 2), nullable=True)
    legacy_supplier_cost_snapshot = db.Column(db.Numeric(12, 2), nullable=True)
    legacy_inbound_shipping_cost_snapshot = db.Column(db.Numeric(12, 2), nullable=True)
    markup_percent = db.Column(db.Numeric(8, 2), default=0.00)
    target_margin_percent = db.Column(db.Numeric(8, 2), nullable=True)
    selling_price = db.Column(db.Numeric(12, 2), default=0.00)

    length_cm = db.Column(db.Numeric(10, 2))
    width_cm = db.Column(db.Numeric(10, 2))
    height_cm = db.Column(db.Numeric(10, 2))

    # DB-generated (STORED) columns — Postgres computes these, never set in Python
    cbm = db.Column(
        db.Numeric(12, 6),
        Computed(
            "(COALESCE(length_cm,0) * COALESCE(width_cm,0) * COALESCE(height_cm,0) / 1000000.0)",
            persisted=True,
        ),
    )
    volumetric_kg = db.Column(
        db.Numeric(12, 3),
        Computed(
            "(COALESCE(length_cm,0) * COALESCE(width_cm,0) * COALESCE(height_cm,0) / 5000.0)",
            persisted=True,
        ),
    )

    actual_weight_kg = db.Column(db.Numeric(10, 3))
    stock = db.Column(db.Integer, default=0)
    created_at = db.Column(db.DateTime, default=datetime.utcnow)

    # Stage 6: reference-only estimate using a flat default rate (not state-specific).
    # Recomputed in app code (not a Postgres GENERATED column) because it depends on
    # MonthlyShippingRate, a separate table — see app/services/rates.py.
    estimated_shipping_cost = db.Column(db.Numeric(12, 2))

    sale_items = db.relationship("SaleItem", backref="product", lazy=True)
    stock_logs = db.relationship("StockLog", backref="product", lazy=True)

    def __repr__(self):
        return f"<Product {self.sku or self.name}>"




class ProductIdentifier(db.Model):
    """Current and retired product identifiers; values resolve to immutable products."""
    __tablename__ = "product_identifiers"
    __table_args__ = (
        db.UniqueConstraint("normalized_value", name="uq_product_identifier_normalized_value"),
        db.Index("ix_product_identifiers_product_status", "product_id", "status"),
        db.CheckConstraint("status IN ('active', 'retired')", name="ck_product_identifier_status"),
    )

    id = db.Column(db.Integer, primary_key=True)
    product_id = db.Column(db.Integer, db.ForeignKey("products.id", ondelete="CASCADE"), nullable=False, index=True)
    value = db.Column(db.String(128), nullable=False)
    normalized_value = db.Column(db.String(128), nullable=False)
    status = db.Column(db.String(12), nullable=False, default="active", server_default="active")
    source = db.Column(db.String(20), nullable=False, default="generated", server_default="generated")
    created_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow)
    retired_at = db.Column(db.DateTime, nullable=True)

    product = db.relationship("Product", backref=db.backref("identifiers", lazy="selectin", cascade="all, delete-orphan"))


# ---------------------------------------------------------------------------
# 3. COURIER_RATES
# ---------------------------------------------------------------------------
class CourierRate(db.Model):
    __tablename__ = "courier_rates"

    id = db.Column(db.Integer, primary_key=True)
    state = db.Column(db.String(100), nullable=False, unique=True)
    rate_per_cbm = db.Column(db.Numeric(12, 2), default=600000.00)

    def __repr__(self):
        return f"<CourierRate {self.state}: {self.rate_per_cbm}>"


# ---------------------------------------------------------------------------
# MONTHLY_SHIPPING_RATES — Stage 6. The flat CBM rate changes month to month;
# this table lets it be recorded per month so the correct historical rate can
# be looked up later (e.g. when a batch arrives and the final cost is locked in).
# ---------------------------------------------------------------------------
class MonthlyShippingRate(db.Model):
    __tablename__ = "monthly_shipping_rates"

    id = db.Column(db.Integer, primary_key=True)
    month = db.Column(db.Date, nullable=False, unique=True)  # always stored as the 1st of the month
    rate_per_cbm = db.Column(db.Numeric(12, 2), nullable=False)

    def __repr__(self):
        return f"<MonthlyShippingRate {self.month.strftime('%Y-%m')}: {self.rate_per_cbm}>"


# ---------------------------------------------------------------------------
# MONTHLY_AIR_RATES — monthly AIR shipping rate per true kg.
# ---------------------------------------------------------------------------
class MonthlyAirRate(db.Model):
    __tablename__ = "monthly_air_rates"
    __table_args__ = (
        db.UniqueConstraint("month", "rate_type", name="uq_monthly_air_rate_month_type"),
    )

    TYPE_NORMAL = "normal"
    TYPE_EXPRESS = "express"
    TYPES = (TYPE_NORMAL, TYPE_EXPRESS)

    id = db.Column(db.Integer, primary_key=True)
    month = db.Column(db.Date, nullable=False)
    rate_type = db.Column(db.String(16), nullable=False, default=TYPE_NORMAL, server_default=TYPE_NORMAL)
    rate_per_kg = db.Column(db.Numeric(12, 2), nullable=False)

    def __repr__(self):
        return f"<MonthlyAirRate {self.rate_type} {self.month.strftime('%Y-%m')}: {self.rate_per_kg}>"


# ---------------------------------------------------------------------------
# SHIPMENT_BATCHES — Stage 6. An inbound consignment from the supplier
# containing many customers' sales, arriving together (60-70 day window).
# ---------------------------------------------------------------------------
class ShipmentBatch(db.Model):
    __tablename__ = "shipment_batches"

    STATUS_IN_TRANSIT = "In Transit"
    STATUS_ARRIVED = "Arrived - Awaiting Shipping Payment"
    # Stage 8: settlement moved to the individual Sale level (Sale.shipping_payment_settled).
    # This constant/column is kept for backward compatibility with pre-Stage-8 data only —
    # no new code sets a whole batch to this status.
    STATUS_SETTLED = "Payment Settled - Ready for Delivery"

    MODE_AIR = "air"
    MODE_AIR_EXPRESS = "air_express"
    AIR_MODES = (MODE_AIR, MODE_AIR_EXPRESS)
    MODE_SEA = "sea"
    MODES = (MODE_AIR, MODE_AIR_EXPRESS, MODE_SEA)

    id = db.Column(db.Integer, primary_key=True)
    name = db.Column(db.String(255), nullable=False)
    transport_mode = db.Column(db.String(20), nullable=False, default=MODE_SEA, server_default=MODE_SEA)
    status = db.Column(db.String(50), default=STATUS_IN_TRANSIT)
    departed_at = db.Column(db.DateTime)
    arrived_at = db.Column(db.DateTime)
    payment_settled_at = db.Column(db.DateTime)
    notes = db.Column(db.Text)
    created_at = db.Column(db.DateTime, default=datetime.utcnow)

    sales = db.relationship("Sale", backref="batch", lazy=True)
    stock_purchases = db.relationship("StockPurchase", backref="batch", lazy=True)

    @property
    def is_air(self):
        return self.transport_mode in self.AIR_MODES

    @property
    def mode_label(self):
        return ("Express Air" if self.transport_mode == self.MODE_AIR_EXPRESS else "Normal Air") if self.is_air else "Sea"

    def __repr__(self):
        return f"<ShipmentBatch {self.name}: {self.status}>"



# ---------------------------------------------------------------------------
# LOGISTICS COMPANIES — configurable last-mile courier providers and tariffs.
# Rates use chargeable weight = max(actual kg, volumetric kg).
# ---------------------------------------------------------------------------
class LogisticsCompany(db.Model):
    __tablename__ = "logistics_companies"

    id = db.Column(db.Integer, primary_key=True)
    name = db.Column(db.String(160), nullable=False, unique=True)
    contact_phone = db.Column(db.String(50))
    website = db.Column(db.String(255))
    tracking_url_template = db.Column(db.String(500))
    is_active = db.Column(db.Boolean, nullable=False, default=True, server_default="true")
    created_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow)

    rates = db.relationship(
        "LogisticsCompanyRate", backref="company", lazy="selectin",
        cascade="all, delete-orphan", order_by="LogisticsCompanyRate.route_type",
    )
    deliveries = db.relationship("Delivery", backref="logistics_company", lazy=True)


class LogisticsCompanyRate(db.Model):
    __tablename__ = "logistics_company_rates"
    __table_args__ = (
        db.CheckConstraint("route_type IN ('interstate', 'intra_city', 'both')", name="ck_logistics_rate_route"),
        db.CheckConstraint("min_weight_kg >= 0", name="ck_logistics_rate_min_weight"),
        db.CheckConstraint("max_weight_kg IS NULL OR max_weight_kg > min_weight_kg", name="ck_logistics_rate_weight_range"),
        db.CheckConstraint("price_per_kg >= 0 AND base_fee >= 0 AND volumetric_divisor > 0", name="ck_logistics_rate_prices"),
    )

    id = db.Column(db.Integer, primary_key=True)
    company_id = db.Column(db.Integer, db.ForeignKey("logistics_companies.id", ondelete="CASCADE"), nullable=False, index=True)
    route_type = db.Column(db.String(20), nullable=False, default="both", server_default="both")
    min_weight_kg = db.Column(db.Numeric(10, 3), nullable=False, default=0, server_default="0")
    max_weight_kg = db.Column(db.Numeric(10, 3))
    base_fee = db.Column(db.Numeric(12, 2), nullable=False, default=0, server_default="0")
    price_per_kg = db.Column(db.Numeric(12, 2), nullable=False, default=0, server_default="0")
    volumetric_divisor = db.Column(db.Numeric(10, 2), nullable=False, default=5000, server_default="5000")
    created_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow)



# ---------------------------------------------------------------------------
# DELIVERIES — Stage 7. Created once a sale's batch is "Payment Settled -
# Ready for Delivery". One Delivery can cover multiple sales when consolidated
# (same phone, name, city or state) into one optional last-mile delivery run.
# Sales may come from different inbound batches and may mix preorder + stock.
# ---------------------------------------------------------------------------
class Delivery(db.Model):
    __tablename__ = "deliveries"

    STATUS_PENDING = "Pending"
    STATUS_OUT_FOR_DELIVERY = "Out for Delivery"
    STATUS_DELIVERED = "Delivered"
    STATUS_RETURN_IN_PROGRESS = "Return in Progress"
    STATUS_RETURNED = "Returned"

    id = db.Column(db.Integer, primary_key=True)
    method = db.Column(db.String(100))  # e.g. Dispatch Rider, Self Pickup, Interstate Courier
    status = db.Column(db.String(50), default=STATUS_PENDING)

    is_consolidated = db.Column(db.Boolean, default=False)
    # 'phone', 'location', or None (single, unconsolidated sale)
    consolidation_type = db.Column(db.String(20))

    # Defaults to the (first) sale's address but is editable — useful when
    # consolidating by location, where the drop-off point may differ slightly.
    delivery_address = db.Column(db.Text)

    notes = db.Column(db.Text)
    created_at = db.Column(db.DateTime, default=datetime.utcnow)
    # Set automatically the moment status becomes "Out for Delivery".
    shipped_at = db.Column(db.DateTime)
    delivered_at = db.Column(db.DateTime)
    returned_at = db.Column(db.DateTime)

    # Operational hand-off and proof-of-delivery details.
    courier_name = db.Column(db.String(120))
    courier_phone = db.Column(db.String(50))
    recipient_name = db.Column(db.String(255))
    proof_reference = db.Column(db.String(255))
    failure_reason = db.Column(db.String(500))

    # Captured fresh for the actual packed parcel, not copied from catalogue estimates.
    package_weight_kg = db.Column(db.Numeric(10, 3))
    package_dimensions = db.Column(db.String(100))
    package_length_cm = db.Column(db.Numeric(10, 2))
    package_width_cm = db.Column(db.Numeric(10, 2))
    package_height_cm = db.Column(db.Numeric(10, 2))
    remarks = db.Column(db.Text)

    # Milestone 4: delivery route, provider, customer contact confirmation and ETA.
    delivery_type = db.Column(db.String(40))
    route_type = db.Column(db.String(20))
    logistics_company_id = db.Column(db.Integer, db.ForeignKey("logistics_companies.id", ondelete="SET NULL"), nullable=True, index=True)
    courier_tracking_number = db.Column(db.String(160))
    courier_estimated_charge = db.Column(db.Numeric(12, 2))
    courier_chargeable_weight_kg = db.Column(db.Numeric(10, 3))
    customer_contact_phone = db.Column(db.String(50))
    customer_sale_phone_snapshot = db.Column(db.String(50))
    customer_phone_confirmed = db.Column(db.Boolean, nullable=False, default=False, server_default="false")
    customer_phone_confirmed_at = db.Column(db.DateTime)
    handler_origin = db.Column(db.String(255))
    route_distance_km = db.Column(db.Numeric(10, 2))
    route_duration_minutes = db.Column(db.Integer)
    expected_delivery_at = db.Column(db.DateTime)

    # Original opened/sealed photos are retained; collage is generated server-side.
    opened_photo_data = db.Column(db.LargeBinary)
    opened_photo_mimetype = db.Column(db.String(50))
    sealed_photo_data = db.Column(db.LargeBinary)
    sealed_photo_mimetype = db.Column(db.String(50))
    collage_photo_data = db.Column(db.LargeBinary)
    collage_photo_mimetype = db.Column(db.String(50))

    sales = db.relationship("Sale", backref="delivery", lazy=True)
    status_events = db.relationship(
        "DeliveryStatusEvent",
        backref="delivery",
        lazy="selectin",
        cascade="all, delete-orphan",
        order_by="DeliveryStatusEvent.created_at",
    )

    def __repr__(self):
        return f"<Delivery #{self.id} {self.status}>"


class DeliveryStatusEvent(db.Model):
    """Append-only operational history for each delivery status transition."""
    __tablename__ = "delivery_status_events"

    id = db.Column(db.Integer, primary_key=True)
    delivery_id = db.Column(
        db.Integer, db.ForeignKey("deliveries.id", ondelete="CASCADE"),
        nullable=False, index=True,
    )
    from_status = db.Column(db.String(50))
    to_status = db.Column(db.String(50), nullable=False)
    note = db.Column(db.String(500))
    changed_by_user_id = db.Column(
        db.Integer, db.ForeignKey("users.id", ondelete="SET NULL"), nullable=True,
    )
    created_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow)
    changed_by = db.relationship("User", foreign_keys=[changed_by_user_id])


# ---------------------------------------------------------------------------
# 4. SALES
# ---------------------------------------------------------------------------
class Sale(db.Model):
    __tablename__ = "sales"

    id = db.Column(db.Integer, primary_key=True)
    # Customer-facing ID shown everywhere instead of the raw numeric id —
    # "OMB-" + 6 random alphanumeric chars, not sequential (see
    # app/services/sales.py generate_order_id). Also doubles as the label's
    # tracking number.
    order_id = db.Column(db.String(20), unique=True, nullable=True)
    # Random public identifier for customer tracking. Never expose the numeric
    # sale id or use the customer-facing order id as the public URL key.
    public_tracking_code = db.Column(db.String(32), unique=True, nullable=True, index=True)
    client_operation_id = db.Column(db.String(100), unique=True, nullable=True)
    sale_date = db.Column(db.Date, default=date.today)
    customer_name = db.Column(db.String(255))
    customer_phone = db.Column(db.String(50))
    customer_address = db.Column(db.Text)
    # Optional. Only used to suggest which deliveries can share a courier bag.
    customer_city = db.Column(db.String(100))
    customer_state = db.Column(db.String(100))
    customer_id = db.Column(db.Integer, db.ForeignKey("customer_accounts.id", ondelete="SET NULL"), nullable=True, index=True)
    customer = db.relationship("CustomerAccount", back_populates="sales")

    order_status = db.Column(db.String(50), default="New")  # New, Packed, Shipped, Delivered, Cancelled

    # 'preorder' (OMB-, stock ignored, shipping settled on arrival) or
    # 'stock' (OMBSTK-, stock deducted, no shipping cost, delivery settled off record).
    sale_type = db.Column(db.String(20), default="preorder", nullable=False, server_default="preorder")

    subtotal_amount = db.Column(db.Numeric(12, 2), default=0.00)
    estimated_shipping_cost = db.Column(db.Numeric(12, 2))  # Backward-compatible sea estimate
    estimated_shipping_sea = db.Column(db.Numeric(12, 2))
    estimated_shipping_air = db.Column(db.Numeric(12, 2))
    estimated_shipping_sea_volume = db.Column(db.Numeric(12, 2))
    estimated_shipping_sea_weight = db.Column(db.Numeric(12, 2))
    estimated_shipping_air_volume = db.Column(db.Numeric(12, 2))
    estimated_shipping_air_weight = db.Column(db.Numeric(12, 2))
    total_amount = db.Column(db.Numeric(12, 2), default=0.00)
    # Estimated net profit is available from the order-time shipping estimate;
    # it is refreshed with actual carrier cost when the batch arrives.
    profit = db.Column(db.Numeric(12, 2))

    payment_status = db.Column(db.String(50), default="Paid")  # Paid, Pending, Partially Paid, Refunded
    notes = db.Column(db.Text)
    created_at = db.Column(db.DateTime, default=datetime.utcnow)

    # Stage 6
    estimated_arrival_start = db.Column(db.Date)  # sale_date + 60 days
    estimated_arrival_end = db.Column(db.Date)    # sale_date + 70 days
    batch_id = db.Column(db.Integer, db.ForeignKey("shipment_batches.id"), nullable=True)
    batch_assigned_at = db.Column(db.DateTime)
    # Locked in only when the batch arrives, using that month's MonthlyShippingRate.
    # Distinct from estimated_shipping_cost (the by-state estimate made at order time).
    actual_shipping_cost = db.Column(db.Numeric(12, 2))
    actual_shipping_volume_cost = db.Column(db.Numeric(12, 2))
    actual_shipping_weight_cost = db.Column(db.Numeric(12, 2))
    # Company-funded packing-order share attributable to this preorder; recovered through its shipping settlement.
    actual_packing_cost = db.Column(db.Numeric(12, 2), nullable=False, default=0, server_default="0")
    shipping_cost_before_discount = db.Column(db.Numeric(12, 2))
    shipping_discount_amount = db.Column(db.Numeric(12, 2), nullable=False, default=0, server_default="0")
    # Stage 8: settlement is per-order, not per-batch — a batch arrives as one unit,
    # but each sale's shipping fee is settled (and its cost locked in) individually,
    # using whatever the monthly rate is at the moment IT is settled.
    shipping_payment_settled = db.Column(db.Boolean, default=False)
    shipping_payment_settled_at = db.Column(db.DateTime)
    # Stage 7: set once this sale is migrated into a Delivery record (possibly
    # consolidated with other sales sharing the same phone number or state).
    delivery_id = db.Column(db.Integer, db.ForeignKey("deliveries.id"), nullable=True)

    items = db.relationship("SaleItem", backref="sale", lazy=True, cascade="all, delete-orphan")
    shipping = db.relationship("Shipping", backref="sale", uselist=False, cascade="all, delete-orphan")
    journey_events = db.relationship("SaleJourneyEvent", backref="sale", lazy=True, cascade="all, delete-orphan", order_by="SaleJourneyEvent.created_at")
    payments = db.relationship("SalePayment", backref="sale", lazy=True, order_by="SalePayment.received_at")

    @property
    def is_stock_sale(self):
        return self.sale_type == "stock"

    @property
    def ready_for_delivery(self):
        """Stock sales have no shipping to settle, so they are ready straight away."""
        return self.order_status != "Cancelled" and (self.is_stock_sale or bool(self.shipping_payment_settled))

    def __repr__(self):
        return f"<Sale #{self.id} {self.customer_name}>"


# ---------------------------------------------------------------------------
# SALE_JOURNEY_EVENTS — audit trail for manually advanced early journey stages.
# ---------------------------------------------------------------------------
class SaleJourneyEvent(db.Model):
    __tablename__ = "sale_journey_events"

    id = db.Column(db.Integer, primary_key=True)
    sale_id = db.Column(db.Integer, db.ForeignKey("sales.id", ondelete="CASCADE"), nullable=False, index=True)
    stage = db.Column(db.String(30), nullable=False)
    created_at = db.Column(db.DateTime, default=datetime.utcnow)
    user_id = db.Column(db.Integer, db.ForeignKey("users.id"), nullable=True)

    def __repr__(self):
        return f"<SaleJourneyEvent sale={self.sale_id} stage={self.stage}>"


# ---------------------------------------------------------------------------
# 5. SALE_ITEMS
# ---------------------------------------------------------------------------
class SaleItem(db.Model):
    __tablename__ = "sale_items"

    id = db.Column(db.Integer, primary_key=True)
    sale_id = db.Column(db.Integer, db.ForeignKey("sales.id", ondelete="CASCADE"), nullable=False)
    product_id = db.Column(db.Integer, db.ForeignKey("products.id"), nullable=True)
    qty = db.Column(db.Integer, nullable=False)

    product_name_snapshot = db.Column(db.String(255), nullable=True)
    product_description_snapshot = db.Column(db.Text, nullable=True)
    length_cm_snapshot = db.Column(db.Numeric(10, 2), nullable=True)
    width_cm_snapshot = db.Column(db.Numeric(10, 2), nullable=True)
    height_cm_snapshot = db.Column(db.Numeric(10, 2), nullable=True)
    actual_weight_kg_snapshot = db.Column(db.Numeric(10, 3), nullable=True)

    # Snapshot pricing at time of sale
    unit_cost = db.Column(db.Numeric(12, 2))
    unit_price = db.Column(db.Numeric(12, 2))
    # Pay Small Small deposit basis; freight is deliberately excluded.
    supplier_cost = db.Column(db.Numeric(12, 2))
    packing_cost = db.Column(db.Numeric(12, 2))

    # Calculated in application logic (Stage 3), not DB-generated,
    # because they depend on courier_rates + sale.customer_state at save time
    line_cbm = db.Column(db.Numeric(12, 6))
    line_volumetric_kg = db.Column(db.Numeric(12, 3))
    # Actual weight of this line (product weight x qty) when the sale was made;
    # NULL on older sales, which fall back to the product's current weight.
    line_weight_kg = db.Column(db.Numeric(12, 3))
    line_shipping_estimate = db.Column(db.Numeric(12, 2))
    line_shipping_volume_estimate_sea = db.Column(db.Numeric(12, 2))
    line_shipping_volume_estimate_air = db.Column(db.Numeric(12, 2))
    line_shipping_weight_estimate = db.Column(db.Numeric(12, 2))
    shared_space_eligible = db.Column(db.Boolean, nullable=False, default=False, server_default="false")
    shared_space_discount_percent = db.Column(db.Numeric(5, 2), nullable=True)
    # Handler's batch-time approval snapshot. A discount is only valid when
    # the packed interior/usable-space assessment is at least 20%.
    shared_space_usable_space_percent = db.Column(db.Numeric(5, 2), nullable=True)
    shared_space_discount_reason = db.Column(db.String(500), nullable=True)
    shipping_cost_before_discount = db.Column(db.Numeric(12, 2), nullable=True)
    shipping_discount_amount = db.Column(db.Numeric(12, 2), nullable=False, default=0, server_default="0")
    actual_shipping_cost = db.Column(db.Numeric(12, 2), nullable=True)

    # Stage 6: which variant/color was ordered on this line, so the right
    # item reaches the right person. Carries through to Delivery in Stage 7.
    variant_note = db.Column(db.String(255))

    def __repr__(self):
        return f"<SaleItem sale={self.sale_id} product={self.product_id} qty={self.qty}>"


# ---------------------------------------------------------------------------
# 6. SHIPPING
# ---------------------------------------------------------------------------
class Shipping(db.Model):
    __tablename__ = "shipping"

    id = db.Column(db.Integer, primary_key=True)
    sale_id = db.Column(db.Integer, db.ForeignKey("sales.id", ondelete="CASCADE"), unique=True, nullable=False)
    courier = db.Column(db.String(100))
    tracking_number = db.Column(db.String(100))

    chargeable_weight_kg = db.Column(db.Numeric(10, 3))  # MAX(actual, volumetric)
    total_cbm = db.Column(db.Numeric(12, 6))

    shipping_status = db.Column(db.String(50), default="Processing")  # Processing, Shipped, In Transit, Delivered
    shipped_at = db.Column(db.DateTime)
    delivered_at = db.Column(db.DateTime)
    notes = db.Column(db.Text)

    def __repr__(self):
        return f"<Shipping sale={self.sale_id} status={self.shipping_status}>"


class ProfitAllocationPeriod(db.Model):
    """One accounting month and its independent payout buckets."""
    __tablename__ = "profit_allocation_periods"

    id = db.Column(db.Integer, primary_key=True)
    period_key = db.Column(db.String(7), nullable=False, unique=True)
    start_date = db.Column(db.Date, nullable=False)
    end_date = db.Column(db.Date, nullable=False)
    status = db.Column(db.String(24), nullable=False, default="outstanding", server_default="outstanding")
    created_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow, server_default=db.func.now())
    allocations = db.relationship("ProfitAllocation", backref="period", lazy="selectin")
    disbursements = db.relationship("ProfitAllocationDisbursement", backref="period", lazy="selectin")


class ProfitAllocation(db.Model):
    """Per-sale immutable 50/30/20 allocation with independent bucket status."""
    __tablename__ = "profit_allocations"
    __table_args__ = (db.UniqueConstraint("sale_id", name="uq_profit_allocation_sale"),)

    id = db.Column(db.Integer, primary_key=True)
    period_id = db.Column(db.Integer, db.ForeignKey("profit_allocation_periods.id", ondelete="RESTRICT"), nullable=False, index=True)
    sale_id = db.Column(db.Integer, db.ForeignKey("sales.id", ondelete="SET NULL"), nullable=True)
    sale_order_id = db.Column(db.String(20), nullable=True)
    sale_customer_name = db.Column(db.String(255), nullable=True)
    reversed_at = db.Column(db.DateTime, nullable=True)
    reversal_reason = db.Column(db.String(40), nullable=True)
    completed_at = db.Column(db.DateTime, nullable=False)
    eligible_profit = db.Column(db.Numeric(12, 2), nullable=False)
    owner_salary = db.Column(db.Numeric(12, 2), nullable=False)
    business_growth = db.Column(db.Numeric(12, 2), nullable=False)
    tax_emergency = db.Column(db.Numeric(12, 2), nullable=False)
    owner_salary_dispensed_at = db.Column(db.DateTime, nullable=True)
    business_growth_dispensed_at = db.Column(db.DateTime, nullable=True)
    tax_emergency_dispensed_at = db.Column(db.DateTime, nullable=True)
    owner_salary_disbursed_amount = db.Column(db.Numeric(12, 2), nullable=False, default=0, server_default="0")
    business_growth_disbursed_amount = db.Column(db.Numeric(12, 2), nullable=False, default=0, server_default="0")
    tax_emergency_disbursed_amount = db.Column(db.Numeric(12, 2), nullable=False, default=0, server_default="0")
    created_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow, server_default=db.func.now())
    sale = db.relationship("Sale", lazy="joined")


class ProfitAllocationAdjustment(db.Model):
    """Auditable negative adjustment reversing a previously transferred sale allocation."""
    __tablename__ = "profit_allocation_adjustments"
    __table_args__ = (db.UniqueConstraint("source_key", name="uq_profit_allocation_adjustment_source"),)

    id = db.Column(db.Integer, primary_key=True)
    period_id = db.Column(db.Integer, db.ForeignKey("profit_allocation_periods.id", ondelete="RESTRICT"), nullable=False, index=True)
    source_key = db.Column(db.String(120), nullable=False)
    sale_order_id = db.Column(db.String(20), nullable=True)
    customer_name = db.Column(db.String(255), nullable=True)
    reason = db.Column(db.String(40), nullable=False)
    eligible_profit = db.Column(db.Numeric(12, 2), nullable=False, default=0, server_default="0")
    owner_salary = db.Column(db.Numeric(12, 2), nullable=False, default=0, server_default="0")
    business_growth = db.Column(db.Numeric(12, 2), nullable=False, default=0, server_default="0")
    tax_emergency = db.Column(db.Numeric(12, 2), nullable=False, default=0, server_default="0")
    created_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow, server_default=db.func.now())
    period = db.relationship("ProfitAllocationPeriod", backref=db.backref("adjustments", lazy="selectin"))


class ProfitAllocationDisbursement(db.Model):
    """One bucket transfer, first sent to accounts and then explicitly dispensed."""
    __tablename__ = "profit_allocation_disbursements"
    __table_args__ = (
        db.UniqueConstraint("period_id", "bucket", name="uq_profit_disbursement_period_bucket"),
        db.UniqueConstraint("transaction_reference", name="uq_profit_disbursement_reference"),
        db.CheckConstraint(
            "status IN ('sent_to_accounts', 'dispensed')",
            name="ck_profit_disbursement_status",
        ),
    )

    id = db.Column(db.Integer, primary_key=True)
    period_id = db.Column(db.Integer, db.ForeignKey("profit_allocation_periods.id", ondelete="RESTRICT"), nullable=False, index=True)
    bucket = db.Column(db.String(32), nullable=False)
    amount = db.Column(db.Numeric(12, 2), nullable=False)
    destination_account = db.Column(db.String(160), nullable=False)
    transaction_reference = db.Column(db.String(160), nullable=False)
    note = db.Column(db.String(500), nullable=True)
    # Legacy fields remain as the immutable sent-to-accounts audit event.
    disbursed_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow)
    disbursed_by_user_id = db.Column(db.Integer, db.ForeignKey("users.id", ondelete="SET NULL"), nullable=True)
    disbursed_by = db.relationship("User", foreign_keys=[disbursed_by_user_id])
    status = db.Column(db.String(24), nullable=False, default="sent_to_accounts", server_default="sent_to_accounts")
    sent_to_accounts_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow)
    sent_to_accounts_by_user_id = db.Column(db.Integer, db.ForeignKey("users.id", ondelete="SET NULL"), nullable=True)
    sent_to_accounts_by = db.relationship("User", foreign_keys=[sent_to_accounts_by_user_id])
    dispensed_at = db.Column(db.DateTime, nullable=True)
    dispensed_by_user_id = db.Column(db.Integer, db.ForeignKey("users.id", ondelete="SET NULL"), nullable=True)
    dispensed_by = db.relationship("User", foreign_keys=[dispensed_by_user_id])

# ---------------------------------------------------------------------------
# AUDIT_LOG — Stage 3 immutable actor/action history.
# ---------------------------------------------------------------------------
class AuditLog(db.Model):
    __tablename__ = "audit_log"

    id = db.Column(db.Integer, primary_key=True)
    user_id = db.Column(db.Integer, db.ForeignKey("users.id"), nullable=True)
    username = db.Column(db.String(80), nullable=True)
    action = db.Column(db.String(120), nullable=False)
    target_type = db.Column(db.String(80), nullable=True)
    target_id = db.Column(db.String(80), nullable=True)
    outcome = db.Column(db.String(30), nullable=False, default="success")
    details_json = db.Column(db.Text, nullable=True)
    ip_address = db.Column(db.String(64), nullable=True)
    user_agent = db.Column(db.String(500), nullable=True)
    created_at = db.Column(db.DateTime, default=datetime.utcnow, nullable=False)

    user = db.relationship("User", backref=db.backref("audit_logs", lazy=True))

    def __repr__(self):
        return f"<AuditLog {self.action} by {self.username or self.user_id}>"

@event.listens_for(Session, "before_flush")
def _enforce_audit_log_append_only(session, flush_context, instances):
    """Prevent normal ORM code from rewriting or deleting historical audit events.

    Deleting a user may null only the actor foreign key; the captured username,
    action, target, outcome, timestamp and details remain preserved.
    """
    for row in session.dirty:
        if not isinstance(row, AuditLog):
            continue
        changed = {
            attribute.key
            for attribute in sa_inspect(row).attrs
            if attribute.history.has_changes()
        }
        if changed == {"user_id"} and row.user_id is None:
            continue
        raise ValueError("Audit history is append-only and cannot be edited.")

    for row in session.deleted:
        if isinstance(row, AuditLog):
            raise ValueError("Audit history is append-only and cannot be deleted.")


# ---------------------------------------------------------------------------
# STAGE 4 — PUSH DEVICES / NOTIFICATION OUTBOX
# ---------------------------------------------------------------------------
class PushDevice(db.Model):
    __tablename__ = "push_devices"

    id = db.Column(db.Integer, primary_key=True)
    user_id = db.Column(db.Integer, db.ForeignKey("users.id", ondelete="CASCADE"), nullable=False)
    token = db.Column(db.Text, nullable=False, unique=True)
    platform = db.Column(db.String(20), nullable=False, default="android")
    # New Android builds opt into explicit stable notification channels. Older
    # installs leave this null so FCM keeps using the legacy/default channel.
    notification_channel_version = db.Column(db.String(20), nullable=True)
    enabled = db.Column(db.Boolean, nullable=False, default=True, server_default="true")
    last_seen_at = db.Column(db.DateTime, default=datetime.utcnow, nullable=False)
    created_at = db.Column(db.DateTime, default=datetime.utcnow, nullable=False)

    user = db.relationship("User", backref=db.backref("push_devices", lazy=True, cascade="all, delete-orphan"))


class NotificationOutbox(db.Model):
    __tablename__ = "notification_outbox"
    __table_args__ = (
        db.Index("ix_notification_outbox_user_id_id", "target_user_id", "id"),
        db.Index("ix_notification_outbox_user_read_id", "target_user_id", "read_at", "id"),
        db.Index("ix_notification_outbox_status_created", "status", "created_at"),
        db.Index("ix_notification_outbox_status_claimed", "status", "claimed_at"),
    )

    id = db.Column(db.Integer, primary_key=True)
    event_type = db.Column(db.String(80), nullable=False)
    target_user_id = db.Column(db.Integer, db.ForeignKey("users.id", ondelete="CASCADE"), nullable=True)
    title = db.Column(db.String(255), nullable=False)
    body = db.Column(db.Text, nullable=False)
    data_json = db.Column(db.JSON, nullable=True)
    status = db.Column(db.String(20), nullable=False, default="pending", server_default="pending")
    attempts = db.Column(db.Integer, nullable=False, default=0, server_default="0")
    last_error = db.Column(db.Text)
    sent_at = db.Column(db.DateTime)
    created_at = db.Column(db.DateTime, default=datetime.utcnow, nullable=False)
    read_at = db.Column(db.DateTime, nullable=True)
    claimed_at = db.Column(db.DateTime, nullable=True)

    target_user = db.relationship("User", backref=db.backref("notification_outbox", lazy=True))


# ---------------------------------------------------------------------------
# CHAT — shared internal team conversation.
# ---------------------------------------------------------------------------
class ChatMessage(db.Model):
    __tablename__ = "chat_messages"

    id = db.Column(db.Integer, primary_key=True)
    sender_user_id = db.Column(
        db.Integer,
        db.ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    content = db.Column(db.Text, nullable=False)
    # Immutable original is retained for moderation/audit. Normal users never
    # receive it after an edit; the primary admin can inspect it.
    original_content = db.Column(db.Text, nullable=True)
    edited_at = db.Column(db.DateTime, nullable=True)
    edited_by_user_id = db.Column(
        db.Integer,
        db.ForeignKey("users.id", ondelete="SET NULL"),
        nullable=True,
    )
    deleted_at = db.Column(db.DateTime, nullable=True)
    deleted_by_user_id = db.Column(
        db.Integer,
        db.ForeignKey("users.id", ondelete="SET NULL"),
        nullable=True,
    )
    # Compressed JPEG/WEBP bytes live in Postgres so Render filesystem
    # volatility cannot lose chat photos. They are purged after 30 days.
    attachment_data = db.Column(db.LargeBinary, nullable=True)
    attachment_mimetype = db.Column(db.String(50), nullable=True)
    attachment_filename = db.Column(db.String(255), nullable=True)
    attachment_created_at = db.Column(db.DateTime, nullable=True)
    # Voice messages are stored durably in Postgres for the same reason as
    # chat photos: Render's local filesystem is not durable across deploys.
    audio_data = db.Column(db.LargeBinary, nullable=True)
    audio_mimetype = db.Column(db.String(50), nullable=True)
    audio_filename = db.Column(db.String(255), nullable=True)
    audio_created_at = db.Column(db.DateTime, nullable=True)
    # Lets offline retries safely replay a send without creating duplicate
    # messages when the first request committed but its response was lost.
    client_operation_id = db.Column(db.String(100), nullable=True, unique=True, index=True)
    reply_to_id = db.Column(
        db.Integer,
        db.ForeignKey("chat_messages.id", ondelete="SET NULL"),
        nullable=True,
        index=True,
    )
    created_at = db.Column(db.DateTime, default=datetime.utcnow, nullable=False, index=True)

    sender = db.relationship(
        "User",
        foreign_keys=[sender_user_id],
        backref=db.backref("chat_messages", lazy=True),
    )
    edited_by = db.relationship("User", foreign_keys=[edited_by_user_id])
    deleted_by = db.relationship("User", foreign_keys=[deleted_by_user_id])
    reply_to = db.relationship(
        "ChatMessage",
        remote_side=[id],
        foreign_keys=[reply_to_id],
        backref=db.backref("replies", lazy=True),
    )
    mentions = db.relationship(
        "ChatMention",
        backref="message",
        cascade="all, delete-orphan",
        lazy=True,
    )

    def __repr__(self):
        return f"<ChatMessage #{self.id} by {self.sender_user_id}>"


class ChatReadCursor(db.Model):
    """The newest team-chat message each active user has read."""

    __tablename__ = "chat_read_cursors"

    user_id = db.Column(
        db.Integer,
        db.ForeignKey("users.id", ondelete="CASCADE"),
        primary_key=True,
    )
    last_read_message_id = db.Column(
        db.Integer,
        db.ForeignKey("chat_messages.id", ondelete="SET NULL"),
        nullable=True,
        index=True,
    )
    updated_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow)

    user = db.relationship("User")
    last_read_message = db.relationship("ChatMessage")


class AnniePrivateMessage(db.Model):
    """Private owner-only conversation with Annie; never appears in team chat."""
    __tablename__ = "annie_private_messages"

    id = db.Column(db.Integer, primary_key=True)
    primary_admin_id = db.Column(
        db.Integer, db.ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False, index=True,
    )
    sender_role = db.Column(db.String(12), nullable=False)  # admin or annie
    content = db.Column(db.Text, nullable=False)
    is_team_draft = db.Column(db.Boolean, nullable=False, default=False, server_default="false")
    team_message_id = db.Column(db.Integer, db.ForeignKey("chat_messages.id", ondelete="SET NULL"), nullable=True)
    created_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow)

    def __repr__(self):
        return f"<AnniePrivateMessage #{self.id} {self.sender_role}>"


class AnnieReplyTask(db.Model):
    """Durable queue entry for one tagged question in team chat."""
    __tablename__ = "annie_reply_tasks"
    __table_args__ = (
        db.Index("ix_annie_reply_tasks_status_claimed", "status", "claimed_at"),
    )

    id = db.Column(db.Integer, primary_key=True)
    message_id = db.Column(
        db.Integer,
        db.ForeignKey("chat_messages.id", ondelete="CASCADE"),
        nullable=False,
        unique=True,
    )
    asker_user_id = db.Column(
        db.Integer,
        db.ForeignKey("users.id", ondelete="SET NULL"),
        nullable=True,
    )
    status = db.Column(db.String(20), nullable=False, default="pending", server_default="pending", index=True)
    attempts = db.Column(db.Integer, nullable=False, default=0, server_default="0")
    created_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow, index=True)
    claimed_at = db.Column(db.DateTime, nullable=True)
    processed_at = db.Column(db.DateTime, nullable=True)
    last_error = db.Column(db.Text, nullable=True)

    message = db.relationship("ChatMessage", backref=db.backref("annie_reply_task", uselist=False))
    asker = db.relationship("User")


class ChatReaction(db.Model):
    __tablename__ = "chat_reactions"

    id = db.Column(db.Integer, primary_key=True)
    message_id = db.Column(
        db.Integer,
        db.ForeignKey("chat_messages.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    user_id = db.Column(
        db.Integer,
        db.ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    emoji = db.Column(db.String(32), nullable=False)
    created_at = db.Column(db.DateTime, default=datetime.utcnow, nullable=False)

    user = db.relationship("User", backref=db.backref("chat_reactions", lazy=True))
    message = db.relationship("ChatMessage", backref=db.backref("reactions", cascade="all, delete-orphan", lazy=True))

    __table_args__ = (
        db.UniqueConstraint("message_id", "user_id", "emoji", name="uq_chat_reaction_message_user_emoji"),
    )


class ChatMention(db.Model):
    __tablename__ = "chat_mentions"

    id = db.Column(db.Integer, primary_key=True)
    message_id = db.Column(
        db.Integer,
        db.ForeignKey("chat_messages.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    user_id = db.Column(
        db.Integer,
        db.ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    created_at = db.Column(db.DateTime, default=datetime.utcnow, nullable=False)

    user = db.relationship(
        "User",
        backref=db.backref("chat_mentions", lazy=True),
    )

    __table_args__ = (
        db.UniqueConstraint("message_id", "user_id", name="uq_chat_mention_message_user"),
    )


# ---------------------------------------------------------------------------
class StockLog(db.Model):
    __tablename__ = "stock_log"

    id = db.Column(db.Integer, primary_key=True)
    product_id = db.Column(db.Integer, db.ForeignKey("products.id"), nullable=False)
    change_qty = db.Column(db.Integer, nullable=False)  # + stock in, - sale
    reason = db.Column(db.String(255))  # 'New Stock', 'Sale #123', 'Damaged'
    created_at = db.Column(db.DateTime, default=datetime.utcnow)

    def __repr__(self):
        return f"<StockLog product={self.product_id} change={self.change_qty}>"


# ---------------------------------------------------------------------------
# MOBILE SYNC
# ---------------------------------------------------------------------------
class MobileChange(db.Model):
    """Append-only change feed consumed by the offline mobile client.

    Each committed ORM mutation to a mobile-relevant model creates one row.
    The monotonically increasing id is the mobile sync cursor.
    """
    __tablename__ = "mobile_changes"

    sequence = db.Column(db.BigInteger().with_variant(db.Integer, "sqlite"), primary_key=True, autoincrement=True)
    entity_type = db.Column(db.String(50), nullable=False)
    entity_id = db.Column(db.String(100), nullable=False)
    operation = db.Column(db.String(20), nullable=False)  # upsert, delete
    payload = db.Column(db.JSON, nullable=True)
    created_at = db.Column(db.DateTime, default=datetime.utcnow, nullable=False)


class MobileOperation(db.Model):
    """Idempotency record for mobile write operations.

    A phone may retry the same operation after a dropped connection. The
    unique user/operation_id pair prevents the server from creating a second
    sale when the first request actually succeeded but its response was lost.
    """
    __tablename__ = "mobile_operations"

    id = db.Column(db.Integer, primary_key=True)
    user_id = db.Column(db.Integer, db.ForeignKey("users.id", ondelete="CASCADE"), nullable=False)
    operation_id = db.Column(db.String(100), nullable=False)
    operation_type = db.Column(db.String(100), nullable=False)
    status = db.Column(db.String(30), nullable=False, default="processing")
    response_code = db.Column(db.Integer)
    response_json = db.Column(db.JSON)
    created_at = db.Column(db.DateTime, default=datetime.utcnow, nullable=False)
    completed_at = db.Column(db.DateTime)

    __table_args__ = (
        db.UniqueConstraint("operation_id", name="uq_mobile_operations_operation_id"),
    )


# ---------------------------------------------------------------------------
# APP_SETTINGS — single row (id always 1). Shipping label size, business
# info, and the logo image itself (stored as bytes, not a file on disk —
# Render's filesystem is wiped on every deploy, so a disk file wouldn't survive).
# ---------------------------------------------------------------------------
class AppSettings(db.Model):
    __tablename__ = "app_settings"

    id = db.Column(db.Integer, primary_key=True)
    updated_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow, onupdate=datetime.utcnow)
    label_width_mm = db.Column(db.Integer, default=100)
    label_height_mm = db.Column(db.Integer, default=150)
    business_name = db.Column(db.String(255))
    business_phone = db.Column(db.String(50))
    instagram_handle = db.Column(db.String(100))
    business_address = db.Column(db.Text)
    logo_data = db.Column(db.LargeBinary)
    logo_mimetype = db.Column(db.String(50))
    # Account customers pay shipping into. Used to fill the "goods have
    # arrived" WhatsApp message, so a change of account is a settings edit,
    # not a code change.
    bank_name = db.Column(db.String(100))
    bank_account_number = db.Column(db.String(50))
    bank_account_name = db.Column(db.String(255))
    # NGN charged per kg of actual product weight, on top of the CBM charge.
    # Editable in Settings so a rate change never needs a code edit.
    shipping_rate_per_kg = db.Column(
        db.Numeric(12, 2), nullable=False, default=1115, server_default="1115"
    )

    def __repr__(self):
        return f"<AppSettings {self.label_width_mm}x{self.label_height_mm}mm>"


# Models whose changes are useful to the offline mobile client. Sensitive
# account/settings data deliberately stays out of the mobile sync feed.
_SYNC_MODELS = (
    Product,
    CourierRate,
    MonthlyShippingRate,
    MonthlyAirRate,
    ShipmentBatch,
    Delivery,
    Sale,
    SaleItem,
    Shipping,
    StockLog,
    SaleJourneyEvent,
)


def _json_value(value):
    if isinstance(value, (datetime, date)):
        return value.isoformat()
    if isinstance(value, Decimal):
        return float(value)
    return value


def _model_payload(obj):
    # Never place binary media in the JSON mobile change feed. Product photos
    # are fetched through the authenticated image endpoint; the sync payload
    # carries only metadata.
    binary_columns = {"image_data", "thumbnail_data", "profile_photo_data", "attachment_data", "opened_photo_data", "sealed_photo_data", "collage_photo_data"}
    return {
        column.name: _json_value(getattr(obj, column.name))
        for column in obj.__table__.columns
        if column.name not in binary_columns
    }


@event.listens_for(Session, "after_flush")
def _record_mobile_sync_changes(session, flush_context):
    # Flask-SQLAlchemy's scoped session class is not guaranteed to be the same
    # class across SQLAlchemy versions, so this listener is intentionally kept
    # narrow. If the session is currently recording sync rows, do not record
    # the SyncChange rows themselves.
    if session.info.get("_recording_sync_changes"):
        return

    changes = []
    for obj in list(session.new):
        if isinstance(obj, _SYNC_MODELS):
            changes.append((obj, "created"))

    for obj in list(session.dirty):
        if isinstance(obj, _SYNC_MODELS) and session.is_modified(obj, include_collections=False):
            changes.append((obj, "updated"))

    for obj in list(session.deleted):
        if isinstance(obj, _SYNC_MODELS):
            changes.append((obj, "deleted"))

    if not changes:
        return

    session.info["_recording_sync_changes"] = True
    try:
        for obj, action in changes:
            entity_id = getattr(obj, "id", None)
            if entity_id is None:
                continue
            payload = None if action == "deleted" else _model_payload(obj)
            session.add(MobileChange(
                entity_type={
                    "products": "product", "sales": "sale", "sale_items": "sale_item",
                    "shipment_batches": "shipment_batch", "deliveries": "delivery",
                    "shipping": "shipping", "courier_rates": "courier_rate",
                    "monthly_shipping_rates": "monthly_shipping_rate",
                    "monthly_air_rates": "monthly_air_rate",
                    "stock_log": "stock_log",
                    "sale_journey_events": "sale_journey_event",
                }.get(obj.__tablename__, obj.__tablename__),
                entity_id=str(entity_id),
                operation="delete" if action == "deleted" else "upsert",
                payload=payload,
            ))
    finally:
        session.info["_recording_sync_changes"] = False


# Append-only verified installment ledger. Shipping payments remain separate.
class SalePayment(db.Model):
    __tablename__ = "sale_payments"
    id = db.Column(db.Integer, primary_key=True)
    sale_id = db.Column(db.Integer, db.ForeignKey("sales.id", ondelete="RESTRICT"), nullable=False, index=True)
    amount = db.Column(db.Numeric(12, 2), nullable=False)
    received_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow, index=True)
    transaction_reference = db.Column(db.String(160), nullable=False, unique=True)
    session_id = db.Column(db.String(160), nullable=True, unique=True)
    payment_method = db.Column(db.String(40), nullable=False, default="bank_transfer", server_default="bank_transfer")
    verified_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow)
    verified_by_user_id = db.Column(db.Integer, db.ForeignKey("users.id"), nullable=True)
    created_by_user_id = db.Column(db.Integer, db.ForeignKey("users.id"), nullable=True)
    is_legacy = db.Column(db.Boolean, nullable=False, default=False, server_default="false")
    notes = db.Column(db.String(500), nullable=True)
    # Corrections are append-preserving: the original payment row remains visible
    # for audit, but a voided row is excluded from all paid/balance calculations.
    voided_at = db.Column(db.DateTime, nullable=True)
    voided_by_user_id = db.Column(db.Integer, db.ForeignKey("users.id", ondelete="SET NULL"), nullable=True)
    void_reason = db.Column(db.String(500), nullable=True)
    verified_by = db.relationship("User", foreign_keys=[verified_by_user_id])
    created_by = db.relationship("User", foreign_keys=[created_by_user_id])
    voided_by = db.relationship("User", foreign_keys=[voided_by_user_id])
    def __repr__(self):
        return f"<SalePayment #{self.id} sale={self.sale_id} amount={self.amount}>"


class CustomerAccount(db.Model):
    """Stable customer profile and account-level deposit/credit ledger."""
    __tablename__ = "customer_accounts"

    id = db.Column(db.Integer, primary_key=True)
    name = db.Column(db.String(255), nullable=False)
    normalized_name = db.Column(db.String(255), nullable=False, unique=True, index=True)
    phone = db.Column(db.String(50), nullable=True)
    address = db.Column(db.Text, nullable=True)
    city = db.Column(db.String(100), nullable=True)
    state = db.Column(db.String(100), nullable=True)
    created_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow)
    updated_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow, onupdate=datetime.utcnow)

    sales = db.relationship("Sale", back_populates="customer", lazy=True)
    ledger_entries = db.relationship(
        "CustomerLedgerEntry", back_populates="customer", lazy=True,
        order_by="CustomerLedgerEntry.created_at",
    )


class CustomerLedgerEntry(db.Model):
    """Append-only account deposit or company credit granted to a customer."""
    __tablename__ = "customer_ledger_entries"

    id = db.Column(db.Integer, primary_key=True)
    customer_id = db.Column(db.Integer, db.ForeignKey("customer_accounts.id", ondelete="RESTRICT"), nullable=False, index=True)
    entry_type = db.Column(db.String(24), nullable=False)  # deposit or credit
    amount = db.Column(db.Numeric(12, 2), nullable=False)
    reference = db.Column(db.String(160), nullable=False, unique=True)
    payment_method = db.Column(db.String(40), nullable=True)
    notes = db.Column(db.String(500), nullable=True)
    created_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow)
    created_by_user_id = db.Column(db.Integer, db.ForeignKey("users.id"), nullable=True)
    voided_at = db.Column(db.DateTime, nullable=True)
    voided_by_user_id = db.Column(db.Integer, db.ForeignKey("users.id", ondelete="SET NULL"), nullable=True)
    void_reason = db.Column(db.String(500), nullable=True)

    customer = db.relationship("CustomerAccount", back_populates="ledger_entries")
    created_by = db.relationship("User", foreign_keys=[created_by_user_id])
    voided_by = db.relationship("User", foreign_keys=[voided_by_user_id])


class ApiSession(db.Model):
    """One independently revocable bearer session per signed-in device."""
    __tablename__ = "api_sessions"
    id = db.Column(db.Integer, primary_key=True)
    user_id = db.Column(db.Integer, db.ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)
    token_hash = db.Column(db.String(64), nullable=False, unique=True, index=True)
    device_id = db.Column(db.String(128), nullable=False)
    device_name = db.Column(db.String(120), nullable=True)
    created_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow)
    last_activity_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow)
    expires_at = db.Column(db.DateTime, nullable=False)
    revoked_at = db.Column(db.DateTime, nullable=True)
    user = db.relationship("User", backref=db.backref("api_sessions", lazy="dynamic", cascade="all, delete-orphan"))

    @property
    def is_active(self):
        now = datetime.utcnow()
        return self.revoked_at is None and self.expires_at > now and now - self.last_activity_at < __import__("datetime").timedelta(hours=6)



class DeviceBiometricCredential(db.Model):
    """A biometric refresh credential scoped to one user's registered device."""
    __tablename__ = "device_biometric_credentials"
    __table_args__ = (
        db.UniqueConstraint("user_id", "device_id", name="uq_device_biometric_user_device"),
    )

    id = db.Column(db.Integer, primary_key=True)
    user_id = db.Column(db.Integer, db.ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)
    device_id = db.Column(db.String(128), nullable=False)
    credential_hash = db.Column(db.String(255), nullable=False)
    created_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow)
    updated_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow)
    revoked_at = db.Column(db.DateTime, nullable=True)
    user = db.relationship("User", backref=db.backref(
        "device_biometric_credentials", lazy="dynamic", cascade="all, delete-orphan"
    ))



# Individual customer parcels carried together by one Delivery run.
delivery_parcel_sales = db.Table(
    "delivery_parcel_sales",
    db.Column("parcel_id", db.Integer, db.ForeignKey("delivery_parcels.id", ondelete="CASCADE"), primary_key=True),
    db.Column("sale_id", db.Integer, db.ForeignKey("sales.id", ondelete="CASCADE"), unique=True, nullable=False),
)


class DeliveryParcel(db.Model):
    __tablename__ = "delivery_parcels"
    STATUS_PENDING = "Pending"
    STATUS_OUT_FOR_DELIVERY = "Out for Delivery"
    STATUS_DELIVERED = "Delivered"
    STATUS_RETURN_IN_PROGRESS = "Return in Progress"
    STATUS_RETURNED = "Returned"

    id = db.Column(db.Integer, primary_key=True)
    delivery_id = db.Column(db.Integer, db.ForeignKey("deliveries.id", ondelete="CASCADE"), nullable=False, index=True)
    customer_name = db.Column(db.String(255))
    customer_phone = db.Column(db.String(50))
    customer_sale_phone_snapshot = db.Column(db.String(50))
    customer_phone_confirmed = db.Column(db.Boolean, nullable=False, default=False, server_default="false")
    customer_phone_confirmed_at = db.Column(db.DateTime)
    delivery_address = db.Column(db.Text)
    status = db.Column(db.String(50), nullable=False, default=STATUS_PENDING, server_default=STATUS_PENDING)
    package_weight_kg = db.Column(db.Numeric(10, 3))
    package_dimensions = db.Column(db.String(100))
    package_length_cm = db.Column(db.Numeric(10, 2))
    package_width_cm = db.Column(db.Numeric(10, 2))
    package_height_cm = db.Column(db.Numeric(10, 2))
    remarks = db.Column(db.Text)
    opened_photo_data = db.Column(db.LargeBinary)
    opened_photo_mimetype = db.Column(db.String(50))
    sealed_photo_data = db.Column(db.LargeBinary)
    sealed_photo_mimetype = db.Column(db.String(50))
    collage_photo_data = db.Column(db.LargeBinary)
    collage_photo_mimetype = db.Column(db.String(50))
    recipient_name = db.Column(db.String(255))
    proof_reference = db.Column(db.String(255))
    failure_reason = db.Column(db.String(500))
    courier_tracking_number = db.Column(db.String(160))
    courier_estimated_charge = db.Column(db.Numeric(12, 2))
    courier_chargeable_weight_kg = db.Column(db.Numeric(10, 3))
    expected_delivery_at = db.Column(db.DateTime)
    shipped_at = db.Column(db.DateTime)
    delivered_at = db.Column(db.DateTime)
    returned_at = db.Column(db.DateTime)
    created_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow)
    delivery = db.relationship("Delivery", backref=db.backref("parcels", lazy="selectin", cascade="all, delete-orphan"))
    sales = db.relationship("Sale", secondary=delivery_parcel_sales, lazy="selectin")
    notifications = db.relationship("DeliveryNotification", back_populates="parcel", lazy="selectin", cascade="all, delete-orphan")
    status_events = db.relationship("DeliveryParcelStatusEvent", back_populates="parcel", lazy="selectin", cascade="all, delete-orphan", order_by="DeliveryParcelStatusEvent.created_at")


class DeliveryNotification(db.Model):
    __tablename__ = "delivery_notifications"
    id = db.Column(db.Integer, primary_key=True)
    parcel_id = db.Column(db.Integer, db.ForeignKey("delivery_parcels.id", ondelete="CASCADE"), nullable=False, index=True)
    channel = db.Column(db.String(30), nullable=False, default="whatsapp")
    recipient_phone = db.Column(db.String(50), nullable=False)
    message = db.Column(db.Text, nullable=False)
    status = db.Column(db.String(30), nullable=False, default="prepared")
    error = db.Column(db.String(500))
    attempt_number = db.Column(db.Integer, nullable=False, default=1)
    created_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow)
    created_by_user_id = db.Column(db.Integer, db.ForeignKey("users.id", ondelete="SET NULL"))
    parcel = db.relationship("DeliveryParcel", back_populates="notifications")


class DeliveryParcelStatusEvent(db.Model):
    __tablename__ = "delivery_parcel_status_events"
    id = db.Column(db.Integer, primary_key=True)
    parcel_id = db.Column(db.Integer, db.ForeignKey("delivery_parcels.id", ondelete="CASCADE"), nullable=False, index=True)
    from_status = db.Column(db.String(50))
    to_status = db.Column(db.String(50), nullable=False)
    note = db.Column(db.String(500))
    changed_by_user_id = db.Column(db.Integer, db.ForeignKey("users.id", ondelete="SET NULL"))
    created_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow)
    parcel = db.relationship("DeliveryParcel", back_populates="status_events")


# ---------------------------------------------------------------------------
# PHASE 1 — STOCK PROCUREMENT, PROGRESSIVE RECEIVING AND INVENTORY COST LOTS
# ---------------------------------------------------------------------------
class StockPurchase(db.Model):
    __tablename__ = "stock_purchases"
    __table_args__ = (db.CheckConstraint("capital_rate_percent >= 0", name="ck_stock_purchase_capital_rate"),)

    id = db.Column(db.Integer, primary_key=True)
    reference = db.Column(db.String(32), unique=True, nullable=False, index=True)
    supplier_name = db.Column(db.String(255), nullable=False)
    supplier_phone = db.Column(db.String(80))
    purchase_date = db.Column(db.Date, nullable=False, default=date.today)
    currency = db.Column(db.String(8), nullable=False, default="CNY", server_default="CNY")
    exchange_rate = db.Column(db.Numeric(14, 6), nullable=False, default=1, server_default="1")
    capital_rate_percent = db.Column(db.Numeric(8, 4), nullable=False, default=0, server_default="0")
    storage_mode = db.Column(db.String(16), nullable=False, default="actual", server_default="actual")
    status = db.Column(db.String(24), nullable=False, default="draft", server_default="draft", index=True)
    shipment_batch_id = db.Column(db.Integer, db.ForeignKey("shipment_batches.id", ondelete="RESTRICT"), nullable=True, index=True)
    notes = db.Column(db.Text)
    created_by_user_id = db.Column(db.Integer, db.ForeignKey("users.id", ondelete="SET NULL"))
    created_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow)
    updated_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow, onupdate=datetime.utcnow)
    items = db.relationship("StockPurchaseItem", backref="purchase", lazy="selectin", cascade="all, delete-orphan")
    payments = db.relationship("StockPurchasePayment", backref="purchase", lazy="selectin", cascade="all, delete-orphan")
    expenses = db.relationship("StockPurchaseExpense", backref="purchase", lazy="selectin", cascade="all, delete-orphan")
    receipts = db.relationship("StockReceipt", backref="purchase", lazy="selectin", cascade="all, delete-orphan")


class StockPurchaseItem(db.Model):
    __tablename__ = "stock_purchase_items"
    __table_args__ = (
        db.CheckConstraint("quantity_ordered > 0", name="ck_stock_item_ordered_positive"),
        db.CheckConstraint("supplier_unit_cost >= 0", name="ck_stock_item_cost_nonnegative"),
    )
    id = db.Column(db.Integer, primary_key=True)
    purchase_id = db.Column(db.Integer, db.ForeignKey("stock_purchases.id", ondelete="CASCADE"), nullable=False, index=True)
    product_id = db.Column(db.Integer, db.ForeignKey("products.id", ondelete="RESTRICT"), nullable=False, index=True)
    product_name_snapshot = db.Column(db.String(255), nullable=False)
    quantity_ordered = db.Column(db.Integer, nullable=False)
    supplier_unit_cost = db.Column(db.Numeric(14, 4), nullable=False)
    storage_rate_per_cbm_day = db.Column(db.Numeric(14, 4), nullable=False, default=0, server_default="0")
    storage_grace_days = db.Column(db.Integer, nullable=False, default=0, server_default="0")
    # Immutable stock-intake shipping snapshot. Air uses true kg only; Sea uses CBM plus packing.
    shipping_method = db.Column(db.String(16), nullable=False, default="sea", server_default="sea")
    shipping_weight_kg = db.Column(db.Numeric(14, 3), nullable=False, default=0, server_default="0")
    shipping_cbm = db.Column(db.Numeric(14, 6), nullable=False, default=0, server_default="0")
    shipping_rate = db.Column(db.Numeric(14, 2), nullable=False, default=0, server_default="0")
    packing_rate = db.Column(db.Numeric(14, 2), nullable=False, default=0, server_default="0")
    shipping_cost_total = db.Column(db.Numeric(14, 2), nullable=False, default=0, server_default="0")
    # New intakes pay packing-weight cost at intake; CBM freight is settled once at batch arrival.
    # False is the legacy default so pre-existing freight snapshots are never charged twice.
    batch_freight_pending = db.Column(db.Boolean, nullable=False, default=False, server_default="false")
    batch_freight_rate = db.Column(db.Numeric(14, 2), nullable=False, default=0, server_default="0")
    batch_freight_cost_total = db.Column(db.Numeric(14, 2), nullable=False, default=0, server_default="0")
    batch_freight_recorded_at = db.Column(db.DateTime, nullable=True)
    created_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow)
    product = db.relationship("Product")


class StockPurchasePayment(db.Model):
    __tablename__ = "stock_purchase_payments"
    __table_args__ = (
        db.CheckConstraint("amount_ngn > 0", name="ck_stock_payment_amount_positive"),
        db.CheckConstraint("funding_source IN ('business', 'other')", name="ck_stock_payment_funding_source"),
    )
    id = db.Column(db.Integer, primary_key=True)
    purchase_id = db.Column(db.Integer, db.ForeignKey("stock_purchases.id", ondelete="CASCADE"), nullable=False, index=True)
    amount_original = db.Column(db.Numeric(14, 2), nullable=False)
    currency = db.Column(db.String(8), nullable=False)
    exchange_rate = db.Column(db.Numeric(14, 6), nullable=False)
    amount_ngn = db.Column(db.Numeric(14, 2), nullable=False)
    funding_source = db.Column(db.String(16), nullable=False, default="business", server_default="business")
    payment_method = db.Column(db.String(32), nullable=False, default="bank_transfer", server_default="bank_transfer")
    transaction_reference = db.Column(db.String(160))
    paid_at = db.Column(db.DateTime, nullable=False)
    note = db.Column(db.String(500))
    created_by_user_id = db.Column(db.Integer, db.ForeignKey("users.id", ondelete="SET NULL"))
    created_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow)


class StockPurchaseExpense(db.Model):
    __tablename__ = "stock_purchase_expenses"
    __table_args__ = (
        db.CheckConstraint("amount_ngn > 0", name="ck_stock_expense_amount_positive"),
        db.CheckConstraint("funding_source IN ('business', 'other')", name="ck_stock_expense_funding_source"),
    )
    id = db.Column(db.Integer, primary_key=True)
    purchase_id = db.Column(db.Integer, db.ForeignKey("stock_purchases.id", ondelete="CASCADE"), nullable=False, index=True)
    category = db.Column(db.String(32), nullable=False)
    description = db.Column(db.String(255))
    amount_original = db.Column(db.Numeric(14, 2), nullable=False)
    currency = db.Column(db.String(8), nullable=False)
    exchange_rate = db.Column(db.Numeric(14, 6), nullable=False)
    amount_ngn = db.Column(db.Numeric(14, 2), nullable=False)
    funding_source = db.Column(db.String(16), nullable=False, default="business", server_default="business")
    paid_at = db.Column(db.DateTime, nullable=True)
    service_from = db.Column(db.Date, nullable=True)
    service_to = db.Column(db.Date, nullable=True)
    is_estimate = db.Column(db.Boolean, nullable=False, default=False, server_default="false")
    actualizes_expense_id = db.Column(db.Integer, db.ForeignKey("stock_purchase_expenses.id", ondelete="SET NULL"))
    purchase_item_id = db.Column(db.Integer, db.ForeignKey("stock_purchase_items.id", ondelete="RESTRICT"), nullable=True, index=True)
    packing_order_expense_id = db.Column(db.Integer, db.ForeignKey("packing_order_expenses.id", ondelete="SET NULL"), nullable=True, index=True)
    created_by_user_id = db.Column(db.Integer, db.ForeignKey("users.id", ondelete="SET NULL"))
    created_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow)
    actualizes = db.relationship("StockPurchaseExpense", remote_side="StockPurchaseExpense.id", uselist=False)


class StockPurchaseEvent(db.Model):
    __tablename__ = "stock_purchase_events"
    id = db.Column(db.Integer, primary_key=True)
    purchase_id = db.Column(db.Integer, db.ForeignKey("stock_purchases.id", ondelete="CASCADE"), nullable=False, index=True)
    event_type = db.Column(db.String(40), nullable=False, index=True)
    event_at = db.Column(db.DateTime, nullable=False)
    details = db.Column(db.String(1000))
    actor_user_id = db.Column(db.Integer, db.ForeignKey("users.id", ondelete="SET NULL"))
    created_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow)
    actor_user = db.relationship("User")
    purchase = db.relationship("StockPurchase", backref=db.backref("events", lazy="selectin", cascade="all, delete-orphan"))



class PackingOrder(db.Model):
    """A physical packing run consolidating stock intakes."""
    __tablename__ = "packing_orders"
    __table_args__ = (db.CheckConstraint("status IN ('draft', 'packed')", name="ck_packing_order_status"),)
    id = db.Column(db.Integer, primary_key=True)
    reference = db.Column(db.String(32), unique=True, nullable=False, index=True)
    name = db.Column(db.String(160), nullable=False)
    status = db.Column(db.String(16), nullable=False, default="draft", server_default="draft")
    notes = db.Column(db.Text)
    created_by_user_id = db.Column(db.Integer, db.ForeignKey("users.id", ondelete="SET NULL"))
    created_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow)
    updated_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow, onupdate=datetime.utcnow)
    purchases = db.relationship("PackingOrderPurchase", backref="packing_order", lazy="selectin", cascade="all, delete-orphan")
    sales = db.relationship("PackingOrderSale", backref="packing_order", lazy="selectin", cascade="all, delete-orphan")
    expenses = db.relationship("PackingOrderExpense", backref="packing_order", lazy="selectin", cascade="all, delete-orphan")


class PackingOrderPurchase(db.Model):
    __tablename__ = "packing_order_purchases"
    __table_args__ = (
        db.UniqueConstraint("packing_order_id", "purchase_id", name="uq_packing_order_purchase"),
        db.UniqueConstraint("purchase_id", name="uq_stock_purchase_packing_order"),
    )
    id = db.Column(db.Integer, primary_key=True)
    packing_order_id = db.Column(db.Integer, db.ForeignKey("packing_orders.id", ondelete="CASCADE"), nullable=False, index=True)
    purchase_id = db.Column(db.Integer, db.ForeignKey("stock_purchases.id", ondelete="RESTRICT"), nullable=False, index=True)
    created_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow)
    purchase = db.relationship("StockPurchase")


class PackingOrderSale(db.Model):
    """Preorder sales physically included in the same packing run."""
    __tablename__ = "packing_order_sales"
    __table_args__ = (db.UniqueConstraint("packing_order_id", "sale_id", name="uq_packing_order_sale"), db.UniqueConstraint("sale_id", name="uq_sale_packing_order"))
    id = db.Column(db.Integer, primary_key=True)
    packing_order_id = db.Column(db.Integer, db.ForeignKey("packing_orders.id", ondelete="CASCADE"), nullable=False, index=True)
    sale_id = db.Column(db.Integer, db.ForeignKey("sales.id", ondelete="RESTRICT"), nullable=False, index=True)
    created_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow)
    sale = db.relationship("Sale")


class PackingOrderExpense(db.Model):
    __tablename__ = "packing_order_expenses"
    __table_args__ = (
        db.CheckConstraint("amount_ngn > 0", name="ck_packing_order_expense_positive"),
        db.CheckConstraint("allocation_basis IN ('weight', 'cbm', 'equal')", name="ck_packing_order_expense_basis"),
        db.CheckConstraint("funding_source IN ('business', 'other')", name="ck_packing_order_expense_funding"),
    )
    id = db.Column(db.Integer, primary_key=True)
    packing_order_id = db.Column(db.Integer, db.ForeignKey("packing_orders.id", ondelete="CASCADE"), nullable=False, index=True)
    description = db.Column(db.String(255), nullable=False)
    amount_ngn = db.Column(db.Numeric(14, 2), nullable=False)
    allocation_basis = db.Column(db.String(12), nullable=False)
    funding_source = db.Column(db.String(16), nullable=False, default="business", server_default="business")
    paid_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow)
    created_by_user_id = db.Column(db.Integer, db.ForeignKey("users.id", ondelete="SET NULL"))
    created_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow)
    allocations = db.relationship("PackingOrderExpenseAllocation", backref="expense", lazy="selectin", cascade="all, delete-orphan")


class PackingOrderExpenseAllocation(db.Model):
    __tablename__ = "packing_order_expense_allocations"
    __table_args__ = (
        db.UniqueConstraint("expense_id", "purchase_item_id", name="uq_packing_expense_item"),
        db.UniqueConstraint("expense_id", "sale_item_id", name="uq_packing_expense_sale_item"),
        db.CheckConstraint("amount_ngn >= 0", name="ck_packing_allocation_nonnegative"),
        db.CheckConstraint("(purchase_item_id IS NOT NULL AND sale_item_id IS NULL) OR (purchase_item_id IS NULL AND sale_item_id IS NOT NULL)", name="ck_packing_allocation_one_content"),
    )
    id = db.Column(db.Integer, primary_key=True)
    expense_id = db.Column(db.Integer, db.ForeignKey("packing_order_expenses.id", ondelete="CASCADE"), nullable=False, index=True)
    purchase_item_id = db.Column(db.Integer, db.ForeignKey("stock_purchase_items.id", ondelete="RESTRICT"), nullable=True, index=True)
    sale_item_id = db.Column(db.Integer, db.ForeignKey("sale_items.id", ondelete="RESTRICT"), nullable=True, index=True)
    amount_ngn = db.Column(db.Numeric(14, 2), nullable=False)
    purchase_item = db.relationship("StockPurchaseItem")
    sale_item = db.relationship("SaleItem")


class StockReceipt(db.Model):
    __tablename__ = "stock_receipts"
    __table_args__ = (
        db.CheckConstraint("quantity_received > 0", name="ck_stock_receipt_received_positive"),
        db.CheckConstraint("quantity_damaged >= 0 AND quantity_damaged <= quantity_received", name="ck_stock_receipt_damaged_range"),
        db.CheckConstraint("quantity_sale_ready >= 0 AND quantity_sale_ready <= quantity_received - quantity_damaged", name="ck_stock_receipt_ready_range"),
    )
    id = db.Column(db.Integer, primary_key=True)
    purchase_id = db.Column(db.Integer, db.ForeignKey("stock_purchases.id", ondelete="CASCADE"), nullable=False, index=True)
    purchase_item_id = db.Column(db.Integer, db.ForeignKey("stock_purchase_items.id", ondelete="RESTRICT"), nullable=False, index=True)
    quantity_received = db.Column(db.Integer, nullable=False)
    quantity_damaged = db.Column(db.Integer, nullable=False, default=0, server_default="0")
    quantity_sale_ready = db.Column(db.Integer, nullable=False, default=0, server_default="0")
    arrived_at = db.Column(db.DateTime, nullable=False)
    warehouse_reference = db.Column(db.String(160))
    note = db.Column(db.String(500))
    created_by_user_id = db.Column(db.Integer, db.ForeignKey("users.id", ondelete="SET NULL"))
    created_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow)
    purchase_item = db.relationship("StockPurchaseItem")


class InventoryLot(db.Model):
    __tablename__ = "inventory_lots"
    __table_args__ = (
        db.CheckConstraint("received_quantity > 0 AND remaining_quantity >= 0 AND remaining_quantity <= received_quantity", name="ck_inventory_lot_quantities"),
        db.Index("ix_inventory_lots_fifo", "product_id", "sale_ready_at", "id"),
    )
    id = db.Column(db.Integer, primary_key=True)
    purchase_id = db.Column(db.Integer, db.ForeignKey("stock_purchases.id", ondelete="RESTRICT"), nullable=False, index=True)
    purchase_item_id = db.Column(db.Integer, db.ForeignKey("stock_purchase_items.id", ondelete="RESTRICT"), nullable=False, index=True)
    receipt_id = db.Column(db.Integer, db.ForeignKey("stock_receipts.id", ondelete="RESTRICT"), nullable=False, index=True)
    product_id = db.Column(db.Integer, db.ForeignKey("products.id", ondelete="RESTRICT"), nullable=False, index=True)
    received_quantity = db.Column(db.Integer, nullable=False)
    remaining_quantity = db.Column(db.Integer, nullable=False)
    received_at = db.Column(db.DateTime, nullable=False)
    sale_ready_at = db.Column(db.DateTime, nullable=False)
    supplier_cost_total = db.Column(db.Numeric(14, 2), nullable=False, default=0, server_default="0")
    shipping_cost_total = db.Column(db.Numeric(14, 2), nullable=False, default=0, server_default="0")
    allocated_expense_total = db.Column(db.Numeric(14, 2), nullable=False, default=0, server_default="0")
    capital_cost_total = db.Column(db.Numeric(14, 2), nullable=False, default=0, server_default="0")
    storage_cost_total = db.Column(db.Numeric(14, 2), nullable=False, default=0, server_default="0")
    landed_cost_total = db.Column(db.Numeric(14, 2), nullable=False, default=0, server_default="0")
    unit_cost = db.Column(db.Numeric(14, 2), nullable=False, default=0, server_default="0")
    created_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow)
    purchase = db.relationship("StockPurchase")
    purchase_item = db.relationship("StockPurchaseItem")
    product = db.relationship("Product")


class InventoryLotConsumption(db.Model):
    __tablename__ = "inventory_lot_consumptions"
    __table_args__ = (
        db.CheckConstraint("quantity > 0", name="ck_inventory_consumption_quantity"),
        db.UniqueConstraint("sale_item_id", "inventory_lot_id", name="uq_sale_item_inventory_lot"),
    )
    id = db.Column(db.Integer, primary_key=True)
    sale_item_id = db.Column(db.Integer, db.ForeignKey("sale_items.id", ondelete="RESTRICT"), nullable=False, index=True)
    inventory_lot_id = db.Column(db.Integer, db.ForeignKey("inventory_lots.id", ondelete="RESTRICT"), nullable=False, index=True)
    quantity = db.Column(db.Integer, nullable=False)
    unit_cost_snapshot = db.Column(db.Numeric(14, 2), nullable=False)
    created_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow)
    lot = db.relationship("InventoryLot")
    sale_item = db.relationship("SaleItem")


class InventoryLotAdjustment(db.Model):
    """Traceable quantity removed from a cost layer by a manual stock adjustment."""
    __tablename__ = "inventory_lot_adjustments"
    __table_args__ = (db.CheckConstraint("quantity_removed > 0", name="ck_inventory_lot_adjustment_quantity"),)

    id = db.Column(db.Integer, primary_key=True)
    inventory_lot_id = db.Column(db.Integer, db.ForeignKey("inventory_lots.id", ondelete="RESTRICT"), nullable=False, index=True)
    product_id = db.Column(db.Integer, db.ForeignKey("products.id", ondelete="RESTRICT"), nullable=False, index=True)
    quantity_removed = db.Column(db.Integer, nullable=False)
    unit_cost_snapshot = db.Column(db.Numeric(14, 2), nullable=False)
    reason = db.Column(db.String(500), nullable=False)
    created_by_user_id = db.Column(db.Integer, db.ForeignKey("users.id", ondelete="SET NULL"))
    created_at = db.Column(db.DateTime, nullable=False, default=datetime.utcnow)
    lot = db.relationship("InventoryLot")
    product = db.relationship("Product")
