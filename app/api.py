"""
JSON API for the offline-capable mobile app.

The browser UI continues to use the normal Flask routes. The mobile client uses
/api/v1/* with bearer-token authentication, a bootstrap snapshot, an append-only
sync feed, and idempotent write operations so a dropped connection cannot create
duplicate sales when the phone retries a request.

The older /api/products and /api/sales endpoints are kept for compatibility.
New mobile development should use /api/v1/*.
"""
import base64
import io
import hashlib
import json
import re
import secrets
from datetime import date, datetime, timedelta
from zoneinfo import ZoneInfo
from decimal import Decimal, InvalidOperation, ROUND_HALF_UP
from functools import wraps

from flask import Blueprint, request, jsonify, g, current_app
from werkzeug.security import check_password_hash, generate_password_hash
from werkzeug.utils import secure_filename
from werkzeug.exceptions import RequestEntityTooLarge
from itsdangerous import URLSafeTimedSerializer, BadSignature, SignatureExpired
from sqlalchemy import inspect as sa_inspect, text as sa_text, or_
from sqlalchemy.orm import joinedload, selectinload

from app import db, limiter
from app.services.journey import journey_public, flow_for, manual_stages_for, stage_label, set_manual_stage_bulk, JourneyError
from app.access import require_admin_api
from app.models import (
    User, ApiSession, DeviceBiometricCredential, Product, ProductIdentifier, Sale, SaleItem, SalePayment, CustomerAccount, CustomerLedgerEntry, Shipping, Delivery, DeliveryParcel, DeliveryNotification, DeliveryParcelStatusEvent, DeliveryStatusEvent, ShipmentBatch,
    LogisticsCompany, LogisticsCompanyRate, CourierRate, MonthlyShippingRate, MonthlyAirRate, StockLog, MobileOperation, MobileChange, AuditLog, PushDevice,
    ChatMessage, ChatMention, ChatReaction, ChatReadCursor, NotificationOutbox, AnniePrivateMessage, AnnieReplyTask,
)
from app.services.sales import create_sale, SaleValidationError, shipping_cost_for_items, refresh_sale_profit
from app.services.product_identifiers import ensure_product_sku, replace_with_supplier_barcode, identifier_aliases, generate_oma_sku
from app.services.rates import get_rate_for_month, get_air_rate_for_month, get_volume_rate, get_rate_per_kg, RateMissingError
from app.services.delivery import check_consolidation, find_consolidation_groups
from app.services.audit import record_audit, _schedule_outbox_flush
from app.services.push_notifications import (
    queue_batch_arrival,
    queue_user_notification,
    queue_chat_message_notifications,
    queue_chat_reaction_notification,
    flush_outbox,
)
from app.services.dashboard import get_kpis, get_sales_last_30_days
from app.services.shipment_batches import (
    create_batch,
    mark_arrived,
    mark_unarrived,
    update_batch_sales,
    BatchValidationError,
)

api_bp = Blueprint("api", __name__, url_prefix="/api")

@api_bp.errorhandler(RequestEntityTooLarge)
def api_request_too_large(error):
    request_id = getattr(g, "request_id", "unknown")
    current_app.logger.warning("API request rejected as too large request_id=%s", request_id)
    return jsonify({
        "error": "Request is too large.",
        "message": "Reduce the upload size and try again.",
        "request_id": request_id,
    }), 413


@api_bp.errorhandler(429)
def api_rate_limited(error):
    request_id = getattr(g, "request_id", "unknown")
    retry_after = getattr(error, "retry_after", None)
    response = {
        "error": "Too many requests.",
        "message": "Please wait and try again.",
        "request_id": request_id,
    }
    if retry_after is not None:
        response["retry_after"] = retry_after
    return jsonify(response), 429


@api_bp.errorhandler(500)
def api_internal_server_error(error):
    request_id = getattr(g, "request_id", "unknown")
    current_app.logger.exception("Unhandled API exception request_id=%s", request_id)
    try:
        db.session.rollback()
    except Exception:
        current_app.logger.exception(
            "Database rollback failed while handling API error request_id=%s",
            request_id,
        )
    return jsonify({
        "error": "Internal server error.",
        "message": "The server could not complete this request.",
        "request_id": request_id,
    }), 500


# ---------------------------------------------------------------------------
# Authentication
# ---------------------------------------------------------------------------
def _issue_api_session(user, device_id=None, device_name=None):
    """Issue an independent opaque bearer token; persist only its SHA-256 digest."""
    raw = secrets.token_hex(32)
    now = datetime.utcnow()
    session = ApiSession(
        user_id=user.id,
        token_hash=hashlib.sha256(raw.encode("utf-8")).hexdigest(),
        device_id=(str(device_id or secrets.token_urlsafe(18)).strip()[:128]),
        device_name=(str(device_name or "Mobile device").strip()[:120]),
        created_at=now,
        last_activity_at=now,
        expires_at=now + timedelta(days=30),
    )
    db.session.add(session)
    return raw, session


def _revoke_user_api_sessions(user_id, except_session_id=None):
    query = ApiSession.query.filter_by(user_id=user_id, revoked_at=None)
    if except_session_id is not None:
        query = query.filter(ApiSession.id != except_session_id)
    query.update({"revoked_at": datetime.utcnow()}, synchronize_session=False)


def require_api_token(f):
    @wraps(f)
    def wrapper(*args, **kwargs):
        auth_header = request.headers.get("Authorization", "")
        if not auth_header.startswith("Bearer "):
            return jsonify({"error": "Missing or malformed Authorization header. Use 'Bearer <token>'."}), 401
        token = auth_header[len("Bearer "):].strip()
        digest = hashlib.sha256(token.encode("utf-8")).hexdigest() if token else ""
        now = datetime.utcnow()
        session = ApiSession.query.filter_by(token_hash=digest, revoked_at=None).first() if digest else None
        user = db.session.get(User, session.user_id) if session else None

        # Compatibility path for already-installed clients. New logins always
        # use api_sessions; legacy tokens remain accepted until their own expiry.
        if session is None and token:
            user = User.query.filter_by(api_token=digest).first()
            if user is None:
                legacy = User.query.filter_by(api_token=token).first()
                if legacy is not None:
                    legacy.api_token = digest
                    db.session.commit()
                    user = legacy

        if not user or not user.is_active:
            return jsonify({"error": "This user account is inactive or the session is invalid."}), 401

        last = session.last_activity_at if session else user.api_last_activity_at
        expired = (
            (session is not None and (session.expires_at <= now or last is None or now - last >= timedelta(hours=6)))
            or (session is None and last is not None and now - last >= timedelta(hours=6))
        )
        if expired:
            if session is not None:
                session.revoked_at = now
            else:
                user.api_token = None
                user.api_last_activity_at = None
            record_audit("logout.timeout", target_type="user", target_id=user.id,
                         outcome="success", details={"source": "api", "timeout_minutes": 360}, user=user)
            db.session.commit()
            return jsonify({"error": "Your session expired after 6 hours of inactivity. Please sign in again."}), 401

        if last is None or now - last >= timedelta(minutes=5):
            if session is not None:
                session.last_activity_at = now
            else:
                user.api_last_activity_at = now
            db.session.commit()
        g.api_user = user
        g.api_session = session
        return f(*args, **kwargs)
    return wrapper


def _ensure_api_token(user):
    if not user.api_token:
        raw_token = secrets.token_hex(32)
        user.api_token = hashlib.sha256(raw_token.encode("utf-8")).hexdigest()
        db.session.commit()
        return raw_token


@api_bp.route("/v1/annie/scheduled-reminders", methods=("POST",))
@limiter.limit("10 per minute")
def annie_scheduled_reminders():
    """GitHub Actions OIDC endpoint for the 35-day reminder scheduler."""
    auth = (request.headers.get("Authorization") or "").strip()
    token = auth[7:].strip() if auth.lower().startswith("bearer ") else ""
    if not token:
        return jsonify({"error": "A trusted scheduler identity is required."}), 403

    try:
        import jwt
        jwks = jwt.PyJWKClient(
            "https://token.actions.githubusercontent.com/.well-known/jwks",
            cache_jwk_set=True,
            lifespan=3600,
        )
        signing_key = jwks.get_signing_key_from_jwt(token).key
        claims = jwt.decode(
            token,
            signing_key,
            algorithms=["RS256"],
            audience="oma-db-annie-cron",
            issuer="https://token.actions.githubusercontent.com",
        )
    except Exception:
        current_app.logger.warning("Rejected invalid Annie scheduler identity", exc_info=True)
        return jsonify({"error": "The scheduler identity could not be verified."}), 403

    from app.services.annie import (
        is_trusted_annie_scheduler_claims,
        process_due_payment_reminders,
        process_pending_annie_replies,
    )
    if not is_trusted_annie_scheduler_claims(claims):
        return jsonify({"error": "This workflow is not authorized to run Annie reminders."}), 403

    replies_processed = process_pending_annie_replies(limit=3)
    posted = process_due_payment_reminders()
    return jsonify({
        "assistant": "Annie",
        "replies_processed": replies_processed,
        "reminders_posted": posted,
    }), 200


@api_bp.route("/v1/audit", methods=("GET",))
@require_api_token
def mobile_audit_log():
    if not g.api_user.is_admin:
        return jsonify({"error": "Admin access required."}), 403

    try:
        limit = int(request.args.get("limit", 100))
        offset = int(request.args.get("offset", 0))
    except (TypeError, ValueError):
        return jsonify({"error": "Invalid pagination. Use limit 1–500 and offset 0–100000."}), 400
    if not 1 <= limit <= 500 or not 0 <= offset <= 100000:
        return jsonify({"error": "Invalid pagination. Use limit 1–500 and offset 0–100000."}), 400

    query = AuditLog.query
    action = (request.args.get("action") or "").strip()
    username = (request.args.get("username") or "").strip()
    target_type = (request.args.get("target_type") or "").strip()
    outcome = (request.args.get("outcome") or "").strip()
    search = (request.args.get("search") or "").strip()[:120]

    if action:
        query = query.filter(AuditLog.action == action)
    if username:
        query = query.filter(AuditLog.username.ilike(f"%{username}%"))
    if target_type:
        query = query.filter(AuditLog.target_type == target_type)
    if outcome:
        query = query.filter(AuditLog.outcome == outcome)
    if search:
        pattern = f"%{search}%"
        query = query.filter(or_(
            AuditLog.username.ilike(pattern),
            AuditLog.action.ilike(pattern),
            AuditLog.target_type.ilike(pattern),
            AuditLog.target_id.ilike(pattern),
            AuditLog.details_json.ilike(pattern),
        ))

    since = (request.args.get("since") or "").strip()
    until = (request.args.get("until") or "").strip()
    try:
        if since:
            query = query.filter(
                AuditLog.created_at >= datetime.combine(date.fromisoformat(since), datetime.min.time())
            )
        if until:
            # Date-only end filters are inclusive for the entire calendar day.
            query = query.filter(
                AuditLog.created_at < datetime.combine(
                    date.fromisoformat(until) + timedelta(days=1), datetime.min.time()
                )
            )
    except ValueError:
        return jsonify({"error": "Invalid date filter. Use YYYY-MM-DD for since and until."}), 400

    rows = query.order_by(AuditLog.created_at.desc(), AuditLog.id.desc()).offset(offset).limit(limit).all()
    return jsonify([
        {
            "id": row.id,
            "created_at": row.created_at.isoformat() if row.created_at else None,
            "user_id": row.user_id,
            "username": row.username,
            "action": row.action,
            "target_type": row.target_type,
            "target_id": row.target_id,
            "outcome": row.outcome,
            "details": json.loads(row.details_json) if row.details_json else None,
            "ip_address": row.ip_address,
        }
        for row in rows
    ])


@api_bp.route("/v1/auth/login", methods=("POST",))
@limiter.limit("10 per minute")
def api_login():
    data = request.get_json(silent=True) or {}
    username = (data.get("username") or "").strip()
    password = data.get("password") or ""

    if not username or not password:
        return jsonify({"error": "Username and password are required."}), 400

    user = User.query.filter_by(username=username).first()
    if not user or not user.is_active or not check_password_hash(user.password_hash, password):
        return jsonify({"error": "Invalid username or password."}), 401

    token, session = _issue_api_session(
        user, data.get("device_id"), data.get("device_name")
    )
    biometric_credential = secrets.token_urlsafe(48)
    device_credential = DeviceBiometricCredential.query.filter_by(
        user_id=user.id, device_id=session.device_id
    ).first()
    if device_credential is None:
        device_credential = DeviceBiometricCredential(
            user_id=user.id, device_id=session.device_id
        )
        db.session.add(device_credential)
    device_credential.credential_hash = generate_password_hash(biometric_credential)
    device_credential.updated_at = datetime.utcnow()
    device_credential.revoked_at = None
    record_audit(
        "login",
        target_type="user",
        target_id=user.id,
        details={"source": "api"},
        user=user,
    )
    db.session.commit()
    return jsonify({
        "token": token,
        "session_id": session.id,
        "user": {
            "id": user.id, "username": user.username,
            "role": user.role, "is_admin": user.is_admin,
            "is_primary_admin": user.is_primary_admin,
            "is_active": user.is_active,
        },
        "biometric_credential": biometric_credential,
    })


@api_bp.route("/v1/auth/verify-password", methods=("POST",))
@limiter.limit("20 per minute")
@require_api_token
def verify_password():
    """Verify the currently authenticated user's password without changing it."""
    data = request.get_json(silent=True) or {}
    password = str(data.get("password") or "")
    if not password or not check_password_hash(g.api_user.password_hash, password):
        record_audit(
            "security.password_verify",
            target_type="user",
            target_id=g.api_user.id,
            outcome="failure",
            details={"source": "mobile_approval"},
        )
        db.session.commit()
        return jsonify({"verified": False, "error": "Password is incorrect."}), 401

    record_audit(
        "security.password_verify",
        target_type="user",
        target_id=g.api_user.id,
        outcome="success",
        details={"source": "mobile_approval"},
    )
    db.session.commit()
    return jsonify({"verified": True})


@api_bp.route("/v1/auth/biometric-login", methods=("POST",))
@limiter.limit("10 per minute")
def api_biometric_login():
    """Exchange a previously authenticated device token after local biometric verification."""
    data = request.get_json(silent=True) or {}
    username = str(data.get("username") or "").strip()
    credential = str(data.get("credential") or "").strip()
    device_id = str(data.get("device_id") or "").strip()[:128]
    if not username or not credential or not device_id:
        return jsonify({"error": "Username, biometric credential and device identity are required."}), 400

    user = User.query.filter_by(username=username).first()
    device_credential = (
        DeviceBiometricCredential.query.filter_by(
            user_id=user.id, device_id=device_id, revoked_at=None
        ).first()
        if user is not None else None
    )
    if (
        not user
        or not user.is_active
        or not device_credential
        or not check_password_hash(device_credential.credential_hash, credential)
    ):
        return jsonify({"error": "This username does not have a valid biometric login on this device."}), 401

    token, session = _issue_api_session(
        user, device_id, data.get("device_name")
    )

    record_audit(
        "login.biometric",
        target_type="user",
        target_id=user.id,
        details={"source": "mobile_biometric"},
        user=user,
    )
    db.session.commit()
    return jsonify({
        "token": token,
        "session_id": session.id,
        "user": {
            "id": user.id,
            "username": user.username,
            "role": user.role,
            "is_admin": user.is_admin,
            "is_primary_admin": user.is_primary_admin,
        },
    })


@api_bp.route("/v1/auth/sessions", methods=("GET",))
@require_api_token
def mobile_list_sessions():
    rows = ApiSession.query.filter_by(user_id=g.api_user.id).order_by(ApiSession.created_at.desc()).all()
    return jsonify([{
        "id": row.id, "device_id": row.device_id, "device_name": row.device_name,
        "created_at": row.created_at.isoformat(), "last_activity_at": row.last_activity_at.isoformat(),
        "expires_at": row.expires_at.isoformat(), "revoked_at": row.revoked_at.isoformat() if row.revoked_at else None,
        "current": bool(getattr(g, "api_session", None) and row.id == g.api_session.id),
    } for row in rows])


@api_bp.route("/v1/auth/sessions/<int:session_id>", methods=("DELETE",))
@require_api_token
def mobile_revoke_session(session_id):
    row = ApiSession.query.filter_by(id=session_id, user_id=g.api_user.id).first()
    if row is None:
        return jsonify({"error": "Session not found."}), 404
    if row.revoked_at is not None:
        return jsonify({"ok": True, "already_revoked": True})
    row.revoked_at = datetime.utcnow()
    record_audit("session.revoke", target_type="api_session", target_id=row.id,
                 details={"source": "mobile", "self": bool(getattr(g, "api_session", None) and row.id == g.api_session.id)},
                 user=g.api_user)
    db.session.commit()
    return jsonify({"ok": True})


@api_bp.route("/v1/auth/me", methods=("GET",))
@require_api_token
def api_me():
    u = g.api_user
    return jsonify({
        "id": u.id, "username": u.username,
        "role": u.role, "is_admin": u.is_admin,
        "is_primary_admin": u.is_primary_admin,
    })


@api_bp.route("/v1/sync/operation-status", methods=("POST",))
@require_api_token
def sync_operation_status():
    """Return completed idempotency keys owned by the authenticated staff user.

    This lets a reinstalled/upgraded client recover queue ownership after a
    lost response without guessing which staff account created an operation.
    """
    data = request.get_json(silent=True) or {}
    operation_ids = data.get("operation_ids")
    if not isinstance(operation_ids, list) or len(operation_ids) > 100:
        return jsonify({"error": "operation_ids must be a list of at most 100 ids."}), 400

    ids = []
    for value in operation_ids:
        operation_id = str(value or "").strip()
        if not 8 <= len(operation_id) <= 64:
            return jsonify({"error": "Each operation id must be between 8 and 64 characters."}), 400
        if operation_id not in ids:
            ids.append(operation_id)

    if not ids:
        return jsonify({"completed_operation_ids": []})

    completed = (MobileOperation.query
        .filter(
            MobileOperation.user_id == g.api_user.id,
            MobileOperation.operation_id.in_(ids),
            MobileOperation.status == "completed",
            MobileOperation.response_code < 400,
        )
        .with_entities(MobileOperation.operation_id)
        .all())
    return jsonify({
        "completed_operation_ids": [row[0] for row in completed],
    })


# ---------------------------------------------------------------------------
# JSON serializers
# ---------------------------------------------------------------------------
def _product_json(p):
    return {
        "id": p.id,
        "name": p.name,
        "has_image": bool(p.image_mimetype),
        # image_mimetype is lightweight metadata; touching deferred image_data
        # here would issue one large-BLOB query per product in every catalogue
        # response and defeat the thumbnail endpoint.
        "image_url": f"/api/v1/products/{p.id}/image" if p.image_mimetype else None,
        "image_updated_at": p.image_updated_at.isoformat() if p.image_updated_at else None,
        "sku": p.sku,
        "barcode": p.barcode,
        "retired_skus": identifier_aliases(p),
        "cost": float(p.cost) if g.api_user.is_admin and p.cost is not None else None,
        "supplier_cost": float(p.supplier_cost) if g.api_user.is_admin and p.supplier_cost is not None else None,
        "inbound_shipping_cost": float(p.inbound_shipping_cost) if g.api_user.is_admin and p.inbound_shipping_cost is not None else None,
        "landed_cost": float(p.cost) if g.api_user.is_admin and p.cost is not None else None,
        "markup_percent": float(p.markup_percent) if p.markup_percent is not None else None,
        "target_margin_percent": float(p.target_margin_percent) if p.target_margin_percent is not None else None,
        "selling_price": float(p.selling_price) if p.selling_price is not None else None,
        "gross_profit": float((p.selling_price or Decimal('0')) - (p.cost or Decimal('0'))) if g.api_user.is_admin else None,
        "gross_margin_percent": float((((p.selling_price or Decimal('0')) - (p.cost or Decimal('0'))) / p.selling_price * Decimal('100')) if p.selling_price else Decimal('0')) if g.api_user.is_admin else None,
        "length_cm": float(p.length_cm) if p.length_cm is not None else None,
        "width_cm": float(p.width_cm) if p.width_cm is not None else None,
        "height_cm": float(p.height_cm) if p.height_cm is not None else None,
        "cbm": float(p.cbm) if p.cbm is not None else None,
        "volumetric_kg": float(p.volumetric_kg) if p.volumetric_kg is not None else None,
        "actual_weight_kg": float(p.actual_weight_kg) if p.actual_weight_kg is not None else None,
        "stock": p.stock,
        "estimated_shipping_cost": float(p.estimated_shipping_cost) if p.estimated_shipping_cost is not None else None,
        "created_at": p.created_at.isoformat() if p.created_at else None,
    }


def _sale_json(s):
    journey = journey_public(s)
    return {
        "id": s.id,
        "order_id": s.order_id,
        "client_operation_id": s.client_operation_id,
        "sale_type": s.sale_type or "preorder",
        "ready_for_delivery": s.ready_for_delivery,
        "sale_date": s.sale_date.isoformat() if s.sale_date else None,
        "customer_id": s.customer_id,
        "customer_name": s.customer_name,
        "customer_phone": s.customer_phone,
        "customer_address": s.customer_address,
        "customer_city": s.customer_city,
        "customer_state": s.customer_state,
        "order_status": s.order_status,
        "journey_key": journey["current"],
        "journey_label": journey["current_label"],
        "journey_description": journey["current_description"],
        "journey_mode": journey["mode"],
        "payment_status": s.payment_status,
        "amount_paid": float(sum((p.amount or Decimal("0")) for p in s.payments if not p.voided_at)),
        "product_balance": float(max(Decimal("0"), (s.subtotal_amount or Decimal("0")) - sum((p.amount or Decimal("0")) for p in s.payments if not p.voided_at))),
        "payments": [
            {"id": p.id, "amount": float(p.amount), "received_at": p.received_at.isoformat() if p.received_at else None,
             "transaction_reference": p.transaction_reference, "session_id": p.session_id,
             "payment_method": p.payment_method, "verified_at": p.verified_at.isoformat() if p.verified_at else None,
             "verified_by": p.verified_by.username if p.verified_by else None, "is_legacy": bool(p.is_legacy),
             "voided_at": p.voided_at.isoformat() if p.voided_at else None,
             "voided_by": p.voided_by.username if p.voided_by else None, "void_reason": p.void_reason}
            for p in s.payments
        ],
        "subtotal_amount": float(s.subtotal_amount) if s.subtotal_amount is not None else None,
        "estimated_shipping_cost": float(s.estimated_shipping_cost) if s.estimated_shipping_cost is not None else None,
        "actual_shipping_cost": float(s.actual_shipping_cost) if s.actual_shipping_cost is not None else None,
        "shipping_cost_before_discount": float(s.shipping_cost_before_discount) if s.shipping_cost_before_discount is not None else None,
        "shipping_discount_amount": float(s.shipping_discount_amount or 0),
        "total_amount": float(s.total_amount) if s.total_amount is not None else None,
        "profit": float(s.profit) if g.api_user.is_admin and s.profit is not None else None,
        "shipping_payment_settled": bool(s.shipping_payment_settled),
        "shipping_payment_settled_at": s.shipping_payment_settled_at.isoformat() if s.shipping_payment_settled_at else None,
        "estimated_arrival_start": s.estimated_arrival_start.isoformat() if s.estimated_arrival_start else None,
        "estimated_arrival_end": s.estimated_arrival_end.isoformat() if s.estimated_arrival_end else None,
        "batch_id": s.batch_id,
        "delivery_id": s.delivery_id,
        "notes": s.notes,
        "estimated_shipping_sea": float(s.estimated_shipping_sea) if s.estimated_shipping_sea is not None else None,
        "estimated_shipping_air": float(s.estimated_shipping_air) if s.estimated_shipping_air is not None else None,
        "estimated_shipping_sea_volume": float(s.estimated_shipping_sea_volume) if s.estimated_shipping_sea_volume is not None else None,
        "estimated_shipping_sea_weight": float(s.estimated_shipping_sea_weight) if s.estimated_shipping_sea_weight is not None else None,
        "estimated_shipping_air_volume": float(s.estimated_shipping_air_volume) if s.estimated_shipping_air_volume is not None else None,
        "estimated_shipping_air_weight": float(s.estimated_shipping_air_weight) if s.estimated_shipping_air_weight is not None else None,
        "actual_shipping_volume_cost": float(s.actual_shipping_volume_cost) if s.actual_shipping_volume_cost is not None else None,
        "actual_shipping_weight_cost": float(s.actual_shipping_weight_cost) if s.actual_shipping_weight_cost is not None else None,
        "actual_packing_cost": float(s.actual_packing_cost or 0),
        "batch_transport_mode": s.batch.transport_mode if s.batch is not None else None,
        "created_at": s.created_at.isoformat() if s.created_at else None,
        "items": [
            {
                "id": item.id,
                "product_id": item.product_id,
                "product_name": item.product_name_snapshot or (item.product.name if item.product else None),
                "product_description": item.product_description_snapshot,
                "supplier_cost": float(item.supplier_cost) if g.api_user.is_admin and item.supplier_cost is not None else None,
                "length_cm": float(item.length_cm_snapshot) if item.length_cm_snapshot is not None else None,
                "width_cm": float(item.width_cm_snapshot) if item.width_cm_snapshot is not None else None,
                "height_cm": float(item.height_cm_snapshot) if item.height_cm_snapshot is not None else None,
                "actual_weight_kg": float(item.actual_weight_kg_snapshot) if item.actual_weight_kg_snapshot is not None else None,
                "qty": item.qty,
                "unit_cost": float(item.unit_cost) if g.api_user.is_admin and item.unit_cost is not None else None,
                "unit_price": float(item.unit_price) if item.unit_price is not None else None,
                "line_cbm": float(item.line_cbm) if item.line_cbm is not None else None,
                "line_weight_kg": float(item.line_weight_kg) if item.line_weight_kg is not None else None,
                "line_volumetric_kg": float(item.line_volumetric_kg) if item.line_volumetric_kg is not None else None,
                "line_shipping_estimate": float(item.line_shipping_estimate) if item.line_shipping_estimate is not None else None,
                "shared_space_eligible": bool(item.shared_space_eligible),
                "shared_space_discount_percent": float(item.shared_space_discount_percent) if item.shared_space_discount_percent is not None else None,
                "shared_space_usable_space_percent": float(item.shared_space_usable_space_percent) if item.shared_space_usable_space_percent is not None else None,
                "shared_space_discount_reason": item.shared_space_discount_reason,
                "shipping_cost_before_discount": float(item.shipping_cost_before_discount) if item.shipping_cost_before_discount is not None else None,
                "shipping_discount_amount": float(item.shipping_discount_amount or 0),
                "actual_shipping_cost": float(item.actual_shipping_cost) if item.actual_shipping_cost is not None else None,
                "variant_note": item.variant_note,
            }
            for item in s.items
        ],
    }


def _journey_json(s):
    data = journey_public(s)
    data["tracking_url"] = f"/track/{s.public_tracking_code}" if s.public_tracking_code else None
    return data


def _shipping_json(s):
    return {
        "id": s.id,
        "sale_id": s.sale_id,
        "courier": s.courier,
        "tracking_number": s.tracking_number,
        "chargeable_weight_kg": float(s.chargeable_weight_kg) if s.chargeable_weight_kg is not None else None,
        "total_cbm": float(s.total_cbm) if s.total_cbm is not None else None,
        "shipping_status": s.shipping_status,
        "shipped_at": s.shipped_at.isoformat() if s.shipped_at else None,
        "delivered_at": s.delivered_at.isoformat() if s.delivered_at else None,
        "notes": s.notes,
    }


def _sale_query_with_details():
    """Load the relationships consumed by _sale_json/journey_public in batches."""
    return Sale.query.options(
        selectinload(Sale.items).joinedload(SaleItem.product),
        selectinload(Sale.payments).joinedload(SalePayment.verified_by),
        selectinload(Sale.payments).joinedload(SalePayment.voided_by),
        selectinload(Sale.journey_events),
        joinedload(Sale.batch),
        joinedload(Sale.delivery),
    )



def _delivery_parcel_json(parcel):
    return {"id": parcel.id, "delivery_id": parcel.delivery_id, "customer_name": parcel.customer_name,
        "customer_phone": parcel.customer_phone, "customer_phone_confirmed": bool(parcel.customer_phone_confirmed),
        "customer_phone_confirmed_at": parcel.customer_phone_confirmed_at.isoformat() if parcel.customer_phone_confirmed_at else None,
        "customer_sale_phone_snapshot": parcel.customer_sale_phone_snapshot, "delivery_address": parcel.delivery_address,
        "status": parcel.status, "package_weight_kg": float(parcel.package_weight_kg) if parcel.package_weight_kg is not None else None,
        "package_dimensions": parcel.package_dimensions, "package_length_cm": float(parcel.package_length_cm) if parcel.package_length_cm is not None else None,
        "package_width_cm": float(parcel.package_width_cm) if parcel.package_width_cm is not None else None,
        "package_height_cm": float(parcel.package_height_cm) if parcel.package_height_cm is not None else None,
        "remarks": parcel.remarks, "has_opened_photo": bool(parcel.opened_photo_data), "has_sealed_photo": bool(parcel.sealed_photo_data),
        "has_collage_photo": bool(parcel.collage_photo_data),
        "opened_photo_url": f"/api/v1/delivery-parcels/{parcel.id}/photo/opened" if parcel.opened_photo_data else None,
        "sealed_photo_url": f"/api/v1/delivery-parcels/{parcel.id}/photo/sealed" if parcel.sealed_photo_data else None,
        "collage_photo_url": f"/api/v1/delivery-parcels/{parcel.id}/photo/collage" if parcel.collage_photo_data else None,
        "recipient_name": parcel.recipient_name, "proof_reference": parcel.proof_reference, "failure_reason": parcel.failure_reason,
        "courier_tracking_number": parcel.courier_tracking_number,
        "courier_estimated_charge": float(parcel.courier_estimated_charge) if parcel.courier_estimated_charge is not None else None,
        "courier_chargeable_weight_kg": float(parcel.courier_chargeable_weight_kg) if parcel.courier_chargeable_weight_kg is not None else None,
        "expected_delivery_at": parcel.expected_delivery_at.isoformat() if parcel.expected_delivery_at else None,
        "shipped_at": parcel.shipped_at.isoformat() if parcel.shipped_at else None, "delivered_at": parcel.delivered_at.isoformat() if parcel.delivered_at else None,
        "returned_at": parcel.returned_at.isoformat() if parcel.returned_at else None,
        "return_window_ends_at": (parcel.delivered_at + timedelta(days=7)).isoformat() if parcel.delivered_at else None,
        "return_eligible": bool(parcel.status == DeliveryParcel.STATUS_DELIVERED and parcel.delivered_at and datetime.utcnow() <= parcel.delivered_at + timedelta(days=7)),
        "sale_ids": [s.id for s in parcel.sales], "sales_numbers": [s.order_id for s in parcel.sales if s.order_id],
        "sale_types": list(dict.fromkeys(str(s.sale_type or "preorder") for s in parcel.sales)),
        "sale_phones": [s.customer_phone for s in parcel.sales if s.customer_phone],
        "notifications": [{"id": n.id, "channel": n.channel, "recipient_phone": n.recipient_phone, "status": n.status, "error": n.error, "attempt_number": n.attempt_number, "created_at": n.created_at.isoformat() if n.created_at else None} for n in parcel.notifications],
        "status_history": [{"id": e.id, "from_status": e.from_status, "to_status": e.to_status, "note": e.note, "changed_at": e.created_at.isoformat() if e.created_at else None} for e in parcel.status_events]}


def _delivery_json(d):
    return {
        "id": d.id,
        "method": d.method,
        "status": d.status,
        "is_consolidated": bool(d.is_consolidated),
        "consolidation_type": d.consolidation_type,
        "delivery_address": d.delivery_address,
        "notes": d.notes,
        "created_at": d.created_at.isoformat() if d.created_at else None,
        "shipped_at": d.shipped_at.isoformat() if d.shipped_at else None,
        "delivered_at": d.delivered_at.isoformat() if d.delivered_at else None,
        "returned_at": d.returned_at.isoformat() if d.returned_at else None,
        "return_window_ends_at": (d.delivered_at + timedelta(days=7)).isoformat() if d.delivered_at else None,
        "return_eligible": bool(d.status == Delivery.STATUS_DELIVERED and d.delivered_at and datetime.utcnow() <= d.delivered_at + timedelta(days=7)),
        "package_weight_kg": float(d.package_weight_kg) if d.package_weight_kg is not None else None,
        "package_dimensions": d.package_dimensions,
        "package_length_cm": float(d.package_length_cm) if d.package_length_cm is not None else None,
        "package_width_cm": float(d.package_width_cm) if d.package_width_cm is not None else None,
        "package_height_cm": float(d.package_height_cm) if d.package_height_cm is not None else None,
        "remarks": d.remarks,
        "delivery_type": d.delivery_type,
        "route_type": d.route_type,
        "logistics_company_id": d.logistics_company_id,
        "logistics_company_name": d.logistics_company.name if d.logistics_company else None,
        "courier_tracking_number": d.courier_tracking_number,
        "courier_estimated_charge": float(d.courier_estimated_charge) if d.courier_estimated_charge is not None else None,
        "courier_chargeable_weight_kg": float(d.courier_chargeable_weight_kg) if d.courier_chargeable_weight_kg is not None else None,
        "customer_contact_phone": d.customer_contact_phone,
        "customer_sale_phone_snapshot": d.customer_sale_phone_snapshot,
        "customer_phone_confirmed": bool(d.customer_phone_confirmed),
        "customer_phone_confirmed_at": d.customer_phone_confirmed_at.isoformat() if d.customer_phone_confirmed_at else None,
        "handler_origin": d.handler_origin,
        "route_distance_km": float(d.route_distance_km) if d.route_distance_km is not None else None,
        "route_duration_minutes": d.route_duration_minutes,
        "expected_delivery_at": d.expected_delivery_at.isoformat() if d.expected_delivery_at else None,
        "has_opened_photo": bool(d.opened_photo_data),
        "has_sealed_photo": bool(d.sealed_photo_data),
        "has_collage_photo": bool(d.collage_photo_data),
        "opened_photo_url": f"/api/v1/deliveries/{d.id}/photo/opened" if d.opened_photo_data else None,
        "sealed_photo_url": f"/api/v1/deliveries/{d.id}/photo/sealed" if d.sealed_photo_data else None,
        "collage_photo_url": f"/api/v1/deliveries/{d.id}/photo/collage" if d.collage_photo_data else None,
        "courier_name": d.courier_name,
        "courier_phone": d.courier_phone,
        "recipient_name": d.recipient_name,
        "proof_reference": d.proof_reference,
        "failure_reason": d.failure_reason,
        "status_history": [
            {
                "id": event.id,
                "from_status": event.from_status,
                "to_status": event.to_status,
                "note": event.note,
                "changed_at": event.created_at.isoformat() if event.created_at else None,
                "changed_by": event.changed_by.username if event.changed_by else None,
            }
            for event in d.status_events
        ],
        "sale_ids": [sale.id for sale in d.sales],
        "parcels": [_delivery_parcel_json(parcel) for parcel in d.parcels],
        "parcel_count": len(d.parcels),
    }


def _batch_json(b):
    return {
        "id": b.id,
        "name": b.name,
        "status": b.status,
        "transport_mode": b.transport_mode,
        "departed_at": b.departed_at.isoformat() if b.departed_at else None,
        "arrived_at": b.arrived_at.isoformat() if b.arrived_at else None,
        "payment_settled_at": b.payment_settled_at.isoformat() if b.payment_settled_at else None,
        "notes": b.notes,
        "created_at": b.created_at.isoformat() if b.created_at else None,
        "sale_ids": [sale.id for sale in b.sales],
        "stock_purchase_ids": [purchase.id for purchase in b.stock_purchases],
        "stock_purchases": [{
            "id": purchase.id,
            "reference": purchase.reference,
            "supplier_name": purchase.supplier_name,
            "status": purchase.status,
            "pending_cbm_freight": any(item.batch_freight_pending for item in purchase.items),
            "pending_freight": any(item.batch_freight_pending for item in purchase.items),
            "cbm_freight_cost": float(sum(
                (Decimal(item.batch_freight_cost_total or 0) for item in purchase.items),
                Decimal("0"),
            )),
            "freight_cost": float(sum(
                (Decimal(item.batch_freight_cost_total or 0) for item in purchase.items),
                Decimal("0"),
            )),
            "item_count": len(purchase.items),
            "total_cbm": float(sum(
                (Decimal(item.shipping_cbm or 0) for item in purchase.items),
                Decimal("0"),
            )),
            "total_true_weight_kg": float(sum(
                (Decimal(item.shipping_weight_kg or 0) for item in purchase.items),
                Decimal("0"),
            )),
        } for purchase in b.stock_purchases],
    }


def _chat_attachment_url(message):
    return f"/api/v1/chat/messages/{message.id}/attachment" if message.attachment_data else None


def _chat_audio_url(message):
    return f"/api/v1/chat/messages/{message.id}/audio" if message.audio_data else None


def _chat_cleanup_expired_photos():
    cutoff = datetime.utcnow() - timedelta(days=30)
    rows = ChatMessage.query.filter(
        or_(
            ChatMessage.attachment_data.isnot(None),
            ChatMessage.audio_data.isnot(None),
        ),
        db.or_(
            ChatMessage.attachment_created_at < cutoff,
            ChatMessage.audio_created_at < cutoff,
        ),
    ).all()
    for row in rows:
        if row.attachment_data and row.attachment_created_at and row.attachment_created_at < cutoff:
            row.attachment_data = None
            row.attachment_mimetype = None
            row.attachment_filename = None
            row.attachment_created_at = None
        if row.audio_data and row.audio_created_at and row.audio_created_at < cutoff:
            row.audio_data = None
            row.audio_mimetype = None
            row.audio_filename = None
            row.audio_created_at = None
    if rows:
        db.session.commit()


def _chat_message_json(message):
    reply = message.reply_to
    is_admin = bool(g.api_user.is_admin)
    show_deleted_content = is_admin
    deleted = message.deleted_at is not None
    edited_by = message.edited_by
    show_original = bool(
        message.edited_at
        and (
            g.api_user.is_primary_admin
            or (edited_by is not None and not edited_by.is_admin)
        )
    )
    reactions = {}
    my_reactions = []
    for reaction in message.reactions:
        reactions[reaction.emoji] = reactions.get(reaction.emoji, 0) + 1
        if reaction.user_id == g.api_user.id:
            my_reactions.append(reaction.emoji)

    return {
        "id": message.id,
        "content": message.content if (not deleted or show_deleted_content) else "",
        "original_content": message.original_content if show_original else None,
        "sender_user_id": message.sender_user_id,
        "sender_username": ("Annie" if message.sender and getattr(message.sender, "is_system", False) else message.sender.username) if message.sender else None,
        "sender_is_bot": bool(message.sender and getattr(message.sender, "is_system", False)),
        "sender_profile_photo_url": (
            f"/api/v1/users/{message.sender.id}/avatar"
            if message.sender and message.sender.profile_photo_data
            else None
        ),
        "created_at": message.created_at.isoformat() if message.created_at else None,
        "edited": bool(message.edited_at),
        "edited_at": message.edited_at.isoformat() if message.edited_at else None,
        "deleted": deleted,
        "deleted_at": message.deleted_at.isoformat() if message.deleted_at else None,
        "deleted_by_user_id": message.deleted_by_user_id,
        "attachment_url": _chat_attachment_url(message),
        "attachment_filename": message.attachment_filename if message.attachment_data else None,
        "attachment_mimetype": message.attachment_mimetype if message.attachment_data else None,
        "audio_url": _chat_audio_url(message),
        "audio_filename": message.audio_filename if message.audio_data else None,
        "audio_mimetype": message.audio_mimetype if message.audio_data else None,
        "has_audio": bool(message.audio_data),
        "client_operation_id": message.client_operation_id,
        "reactions": reactions,
        "my_reactions": my_reactions,
        "reply_to": (
            {
                "id": reply.id,
                "content": reply.content if (reply.deleted_at is None or is_admin) else "",
                "original_content": reply.original_content if (
                    reply.edited_at
                    and (
                        g.api_user.is_primary_admin
                        or (reply.edited_by is not None and not reply.edited_by.is_admin)
                    )
                ) else None,
                "sender_user_id": reply.sender_user_id,
                "sender_username": ("Annie" if reply.sender and getattr(reply.sender, "is_system", False) else reply.sender.username) if reply.sender else None,
                "sender_is_bot": bool(reply.sender and getattr(reply.sender, "is_system", False)),
                "sender_profile_photo_url": (
                    f"/api/v1/users/{reply.sender.id}/avatar"
                    if reply.sender and reply.sender.profile_photo_data
                    else None
                ),
                "created_at": reply.created_at.isoformat() if reply.created_at else None,
                "edited": bool(reply.edited_at),
                "deleted": bool(reply.deleted_at),
                "attachment_url": _chat_attachment_url(reply),
                "attachment_filename": reply.attachment_filename if reply.attachment_data else None,
                "attachment_mimetype": reply.attachment_mimetype if reply.attachment_data else None,
                "audio_url": _chat_audio_url(reply),
                "audio_filename": reply.audio_filename if reply.audio_data else None,
                "audio_mimetype": reply.audio_mimetype if reply.audio_data else None,
                "has_audio": bool(reply.audio_data),
            }
            if reply is not None
            else None
        ),
        "mention_user_ids": [mention.user_id for mention in message.mentions],
    }



def _rate_json(r):
    return {
        "id": r.id,
        "state": r.state,
        "rate_per_cbm": float(r.rate_per_cbm) if r.rate_per_cbm is not None else None,
    }


def _monthly_rate_json(r):
    return {
        "id": r.id,
        "month": r.month.isoformat() if r.month else None,
        "rate_per_cbm": float(r.rate_per_cbm) if r.rate_per_cbm is not None else None,
    }


def _stock_log_json(row):
    return {
        "id": row.id,
        "product_id": row.product_id,
        "change_qty": row.change_qty,
        "reason": row.reason,
        "created_at": row.created_at.isoformat() if row.created_at else None,
    }


# ---------------------------------------------------------------------------
# Compatibility endpoints — existing mobile prototype API
# ---------------------------------------------------------------------------
@api_bp.route("/products", methods=("GET",))
@require_api_token
def list_products():
    products = Product.query.order_by(Product.name).all()
    return jsonify([_product_json(p) for p in products])


@api_bp.route("/sales", methods=("GET",))
@require_api_token
def list_sales():
    limit = request.args.get("limit", default=100, type=int)
    sales = Sale.query.order_by(Sale.id.desc()).limit(min(max(limit, 1), 500)).all()
    return jsonify([_sale_json(s) for s in sales])


@api_bp.route("/sales", methods=("POST",))
@require_api_token
def create_sale_api_legacy():
    return _create_sale_api(require_operation_id=False)


# ---------------------------------------------------------------------------
# Version 1 — foundation for the real offline client
# ---------------------------------------------------------------------------
@api_bp.route("/v1/bootstrap", methods=("GET",))
@require_api_token
def bootstrap():
    # Capture the cursor BEFORE reading the snapshot. Any changes that happen
    # while the snapshot is being assembled will have a larger id and will be
    # picked up by the next /sync call instead of being silently skipped.
    cursor = db.session.query(db.func.max(MobileChange.sequence)).scalar() or 0

    return jsonify({
        "cursor": int(cursor),
        "products": [_product_json(x) for x in Product.query.order_by(Product.id).all()],
        "sales": [_sale_json(x) for x in Sale.query.order_by(Sale.id).all()],
        "shipping": [_shipping_json(x) for x in Shipping.query.order_by(Shipping.id).all()],
        "deliveries": [_delivery_json(x) for x in Delivery.query.order_by(Delivery.id).all()],
        "shipment_batches": [_batch_json(x) for x in ShipmentBatch.query.order_by(ShipmentBatch.id).all()],
        "courier_rates": [_rate_json(x) for x in CourierRate.query.order_by(CourierRate.id).all()],
        "monthly_shipping_rates": [_monthly_rate_json(x) for x in MonthlyShippingRate.query.order_by(MonthlyShippingRate.id).all()],
        "stock_logs": [_stock_log_json(x) for x in StockLog.query.order_by(StockLog.id).all()],
    })


def _staff_safe_sync_payload(payload):
    """Remove internal cost/profit fields from append-only sync events for staff."""
    if not isinstance(payload, dict) or g.api_user.is_admin:
        return payload
    safe = dict(payload)
    for key in (
        "cost", "supplier_cost", "inbound_shipping_cost", "landed_cost",
        "unit_cost", "profit", "gross_profit", "gross_margin_percent",
    ):
        safe.pop(key, None)
    return safe


@api_bp.route("/v1/sync", methods=("GET",))
@require_api_token
def sync():
    try:
        cursor = max(int(request.args.get("cursor", 0)), 0)
    except (TypeError, ValueError):
        return jsonify({"error": "cursor must be a non-negative integer."}), 400

    try:
        limit = min(max(int(request.args.get("limit", 500)), 1), 1000)
    except (TypeError, ValueError):
        return jsonify({"error": "limit must be between 1 and 1000."}), 400

    rows = (MobileChange.query
            .filter(MobileChange.sequence > cursor)
            .order_by(MobileChange.sequence.asc())
            .limit(limit + 1)
            .all())

    has_more = len(rows) > limit
    rows = rows[:limit]
    next_cursor = rows[-1].sequence if rows else cursor

    return jsonify({
        "cursor": cursor,
        "next_cursor": int(next_cursor),
        "has_more": has_more,
        "changes": [
            {
                "id": int(row.sequence),
                "entity": row.entity_type,
                "entity_id": row.entity_id,
                "action": "deleted" if row.operation == "delete" else "updated",
                "payload": _staff_safe_sync_payload(row.payload),
                "entity_type": row.entity_type,
                "operation": row.operation,
                "created_at": row.created_at.isoformat() if row.created_at else None,
            }
            for row in rows
        ],
    })


@api_bp.route("/v1/dashboard", methods=("GET",))
@require_api_token
def mobile_dashboard():
    kpis = get_kpis()
    labels, values = get_sales_last_30_days()
    return jsonify({
        "sales_today": float(kpis["sales_today"]),
        "profit_today": float(kpis["profit_today"]),
        "pending_shipments": kpis["pending_shipments"],
        "shipping_owed": float(kpis["shipping_owed"]),
        "low_stock_count": kpis["low_stock_count"],
        "batches_in_transit": kpis["batches_in_transit"],
        "sync_exceptions": kpis["sync_exceptions"],
        "journey_counts": kpis["journey_counts"],
        "sales_last_30_days": {"labels": labels, "values": values},
    })


@api_bp.route("/v1/products", methods=("GET",))
@require_api_token
def v1_products():
    query = Product.query
    search = (request.args.get("q") or "").strip()[:120]
    if search:
        pattern = f"%{search}%"
        query = query.filter(
            or_(
                Product.name.ilike(pattern),
                Product.sku.ilike(pattern),
                Product.barcode.ilike(pattern),
                Product.identifiers.any(ProductIdentifier.value.ilike(pattern)),
            )
        )
    query = query.order_by(Product.name.asc(), Product.id.asc())
    limit = request.args.get("limit", type=int)
    if limit is not None:
        limit = min(max(limit, 1), 500)
        offset = max(request.args.get("offset", 0, type=int) or 0, 0)
        query = query.offset(offset).limit(limit)
    return jsonify([_product_json(product) for product in query.all()])


@api_bp.route("/v1/products/<int:product_id>/generate-oma-sku", methods=("POST",))
@require_api_token
def mobile_generate_oma_sku(product_id):
    data = request.get_json(silent=True) or {}
    try:
        op, existing = _mobile_operation(data)
        if existing:
            return _mobile_replay(existing)
        product = Product.query.filter_by(id=product_id).with_for_update().first_or_404()
        old_sku = product.sku
        new_sku = generate_oma_sku(product)
        record_audit(
            "product.generate_oma_sku",
            target_type="product",
            target_id=product.id,
            details={"previous_sku": old_sku, "new_sku": new_sku},
            user=g.api_user,
        )
        return _mobile_finish(op, "generate_oma_sku", 200, _product_json(product))
    except (ValueError, TypeError) as exc:
        db.session.rollback()
        return jsonify({"error": str(exc)}), 400


@api_bp.route("/v1/products/<int:product_id>/barcode.png", methods=("GET",))
@require_api_token
def product_barcode_image(product_id):
    product = Product.query.get_or_404(product_id)
    if not product.sku:
        return jsonify({"error": "This product does not have an active SKU yet."}), 409
    from app.services.barcodes import generate_barcode_png
    response = current_app.response_class(generate_barcode_png(product.sku), mimetype="image/png")
    response.headers["Content-Disposition"] = f'inline; filename="oma-product-{product.id}-barcode.png"'
    response.headers["Cache-Control"] = "private, no-store"
    return response


@api_bp.route("/v1/products/<int:product_id>/image", methods=("GET",))
@require_api_token
def product_image(product_id):
    product = Product.query.get_or_404(product_id)
    if not product.image_data or not product.image_mimetype:
        return jsonify({"error": "This product has no photo."}), 404
    response = current_app.response_class(product.image_data, mimetype=product.image_mimetype)
    response.headers["Cache-Control"] = "private, no-store, no-cache, must-revalidate"
    return response


@api_bp.route("/v1/products/<int:product_id>/thumbnail", methods=("GET",))
@require_api_token
def product_thumbnail(product_id):
    product = Product.query.get_or_404(product_id)
    if not product.image_data or not product.image_mimetype:
        return jsonify({"error": "This product has no photo."}), 404
    if (
        not product.thumbnail_data
        or product.thumbnail_image_updated_at != product.image_updated_at
    ):
        try:
            from app.services.product_images import make_product_thumbnail
            product.thumbnail_data = make_product_thumbnail(product.image_data)
            product.thumbnail_image_updated_at = product.image_updated_at
            session = db.session()
            previous_sync_flag = session.info.get("_recording_sync_changes")
            session.info["_recording_sync_changes"] = True
            try:
                db.session.commit()
            finally:
                if previous_sync_flag is None:
                    session.info.pop("_recording_sync_changes", None)
                else:
                    session.info["_recording_sync_changes"] = previous_sync_flag
        except Exception:
            db.session.rollback()
            current_app.logger.exception(
                "Could not generate thumbnail for product %s", product_id,
            )
            return jsonify({"error": "Could not prepare the product thumbnail."}), 422
    response = current_app.response_class(
        product.thumbnail_data,
        mimetype="image/jpeg",
    )
    response.headers["Cache-Control"] = "private, no-store, no-cache, must-revalidate"
    response.headers["X-Content-Type-Options"] = "nosniff"
    return response


@api_bp.route("/v1/products/<int:product_id>/image", methods=("POST", "PUT"))
@require_api_token
def upload_product_image(product_id):
    data = request.get_json(silent=True) or {}
    encoded = str(data.get("image_base64") or "").strip()
    if not encoded:
        return jsonify({"error": "image_base64 is required."}), 400
    if encoded.startswith("data:") and "," in encoded:
        encoded = encoded.split(",", 1)[1]
    try:
        raw = base64.b64decode(encoded, validate=True)
    except (ValueError, TypeError):
        return jsonify({"error": "Invalid base64 image data."}), 400
    if len(raw) > 2 * 1024 * 1024:
        return jsonify({"error": "Product photo must be 2 MB or smaller."}), 413
    mimetype = str(data.get("mimetype") or "").lower()
    if mimetype not in {"image/jpeg", "image/png", "image/webp"}:
        return jsonify({"error": "Product photo must be JPG, PNG, or WebP."}), 400
    product = Product.query.get_or_404(product_id)
    try:
        from app.services.product_images import make_product_thumbnail
        thumbnail = make_product_thumbnail(raw)
    except Exception:
        return jsonify({"error": "The uploaded image could not be processed."}), 400


    product.image_data = raw
    product.image_mimetype = mimetype
    product.image_filename = str(data.get("filename") or "")[:255] or None
    product.image_updated_at = datetime.utcnow()
    product.thumbnail_data = thumbnail
    product.thumbnail_image_updated_at = product.image_updated_at
    record_audit("product.image.update", target_type="product", target_id=product.id,
                 details={"source": "api", "mimetype": mimetype, "bytes": len(raw)},
                 user=g.api_user)
    db.session.commit()
    return jsonify(_product_json(product))


@api_bp.route("/v1/products/<int:product_id>/image", methods=("DELETE",))
@require_api_token
def delete_product_image(product_id):
    product = Product.query.get_or_404(product_id)
    product.image_data = None
    product.image_mimetype = None
    product.image_filename = None
    product.image_updated_at = None
    product.thumbnail_data = None
    product.thumbnail_image_updated_at = None
    record_audit("product.image.delete", target_type="product", target_id=product.id,
                 details={"source": "api"}, user=g.api_user)
    db.session.commit()
    return jsonify(_product_json(product))


def _normalize_customer_name(value):
    return " ".join(str(value or "").strip().casefold().split())


def _customer_account_for_sale(name, phone="", address="", city="", state=""):
    normalized = _normalize_customer_name(name)
    if not normalized:
        return None
    customer = CustomerAccount.query.filter_by(normalized_name=normalized).with_for_update().first()
    if customer is None:
        customer = CustomerAccount(name=str(name).strip(), normalized_name=normalized)
        db.session.add(customer)
    customer.name = str(name).strip()
    for field, value in (("phone", phone), ("address", address), ("city", city), ("state", state)):
        cleaned = str(value or "").strip()
        if cleaned:
            setattr(customer, field, cleaned)
    db.session.flush()
    return customer


def _customer_account_json(customer):
    entries = [entry for entry in customer.ledger_entries if entry.voided_at is None]
    deposits = sum((entry.amount for entry in entries if entry.entry_type == "deposit"), Decimal("0"))
    credit = sum((entry.amount for entry in entries if entry.entry_type == "credit"), Decimal("0"))
    balance = deposits - credit
    return {
        "id": customer.id, "name": customer.name, "phone": customer.phone,
        "address": customer.address, "city": customer.city, "state": customer.state,
        "deposit_total": float(deposits), "credit_granted_total": float(credit),
        "available_deposit": float(max(Decimal("0"), balance)),
        "amount_owed": float(max(Decimal("0"), -balance)),
        "ledger": [{
            "id": entry.id, "entry_type": entry.entry_type, "amount": float(entry.amount),
            "reference": entry.reference, "payment_method": entry.payment_method,
            "notes": entry.notes,
            "created_at": entry.created_at.isoformat() if entry.created_at else None,
            "created_by": entry.created_by.username if entry.created_by else None,
            "voided_at": entry.voided_at.isoformat() if entry.voided_at else None,
        } for entry in sorted(customer.ledger_entries, key=lambda row: (row.created_at, row.id), reverse=True)],
    }


@api_bp.route("/v1/customers", methods=("GET",))
@require_api_token
def mobile_customers():
    search = (request.args.get("q") or "").strip()[:120]
    query = CustomerAccount.query
    if search:
        pattern = f"%{search}%"
        query = query.filter(or_(
            CustomerAccount.name.ilike(pattern), CustomerAccount.phone.ilike(pattern),
            CustomerAccount.city.ilike(pattern), CustomerAccount.state.ilike(pattern),
        ))
    rows = query.order_by(CustomerAccount.updated_at.desc(), CustomerAccount.id.desc()).limit(200).all()
    return jsonify([_customer_account_json(row) for row in rows])


@api_bp.route("/v1/customers", methods=("POST",))
@require_api_token
def mobile_create_customer():
    data = request.get_json(silent=True) or {}
    name = str(data.get("name") or "").strip()
    normalized = _normalize_customer_name(name)
    if not normalized:
        return jsonify({"error": "Customer name is required."}), 400
    if len(name) > 255:
        return jsonify({"error": "Customer name is too long."}), 400
    existing = CustomerAccount.query.filter_by(normalized_name=normalized).first()
    if existing:
        return jsonify(_customer_account_json(existing)), 200
    phone = str(data.get("phone") or "").strip() or None
    city = str(data.get("city") or "").strip() or None
    state = str(data.get("state") or "").strip() or None
    if phone and len(phone) > 50:
        return jsonify({"error": "Customer phone must be 50 characters or fewer."}), 400
    if city and len(city) > 100:
        return jsonify({"error": "Customer city must be 100 characters or fewer."}), 400
    if state and len(state) > 100:
        return jsonify({"error": "Customer state must be 100 characters or fewer."}), 400
    customer = CustomerAccount(
        name=name,
        normalized_name=normalized,
        phone=phone,
        address=str(data.get("address") or "").strip() or None,
        city=city,
        state=state,
    )
    db.session.add(customer)
    db.session.flush()
    record_audit(
        "customer.created", target_type="customer", target_id=customer.id,
        details={"name": customer.name}, user=g.api_user,
    )
    db.session.commit()
    return jsonify(_customer_account_json(customer)), 201


@api_bp.route("/v1/customers/<int:customer_id>/ledger", methods=("POST",))
@require_api_token
def mobile_add_customer_ledger_entry(customer_id):
    customer = CustomerAccount.query.filter_by(id=customer_id).with_for_update().first_or_404()
    data = request.get_json(silent=True) or {}
    entry_type = str(data.get("entry_type") or "").strip().lower()
    if entry_type not in {"deposit", "credit"}:
        return jsonify({"error": "Entry type must be deposit or credit."}), 400
    try:
        amount = Decimal(str(data.get("amount")))
    except (InvalidOperation, TypeError, ValueError):
        return jsonify({"error": "Enter a valid amount."}), 400
    if (
        not amount.is_finite()
        or amount <= 0
        or amount > Decimal("9999999999.99")
        or amount.quantize(Decimal("0.01")) != amount
    ):
        return jsonify({"error": "Amount must be positive, within the supported limit, and have no more than two decimal places."}), 400
    reference = str(data.get("reference") or "").strip() or f"CUST-{customer.id}-{secrets.token_hex(8)}"
    if len(reference) > 160:
        return jsonify({"error": "Reference is too long."}), 400
    if CustomerLedgerEntry.query.filter_by(reference=reference).first():
        return jsonify({"error": "This ledger reference has already been used."}), 409
    entry = CustomerLedgerEntry(
        customer_id=customer.id, entry_type=entry_type, amount=amount, reference=reference,
        payment_method=str(data.get("payment_method") or "").strip()[:40] or None,
        notes=str(data.get("notes") or "").strip()[:500] or None,
        created_by_user_id=g.api_user.id,
    )
    db.session.add(entry)
    db.session.flush()
    record_audit(
        f"customer.{entry_type}.recorded", target_type="customer", target_id=customer.id,
        details={"entry_id": entry.id, "amount": str(amount), "reference": reference},
        user=g.api_user,
    )
    db.session.commit()
    return jsonify(_customer_account_json(customer)), 201


@api_bp.route("/v1/sales", methods=("GET",))
@require_api_token
def v1_sales():
    limit = min(max(request.args.get("limit", default=100, type=int), 1), 500)
    offset = max(request.args.get("offset", default=0, type=int), 0)
    search = (request.args.get("q") or "").strip()[:120]
    query = _sale_query_with_details()
    sale_type = (request.args.get("sale_type") or "").strip().lower()
    if sale_type in {"preorder", "stock"}:
        query = query.filter(Sale.sale_type == sale_type)
    if search:
        # Apply filters before pagination and deduplicate sales with multiple
        # matching item rows so the result count/order remains deterministic.
        pattern = f"%{search}%"
        query = (
            query.outerjoin(SaleItem, SaleItem.sale_id == Sale.id)
            .outerjoin(Product, Product.id == SaleItem.product_id)
            .filter(or_(
                Sale.order_id.ilike(pattern),
                Sale.customer_name.ilike(pattern),
                Sale.customer_phone.ilike(pattern),
                Sale.customer_address.ilike(pattern),
                Sale.customer_city.ilike(pattern),
                Sale.customer_state.ilike(pattern),
                Product.name.ilike(pattern),
                Product.sku.ilike(pattern),
            ))
            .distinct()
        )
    sales = (
        query
        .order_by(Sale.id.desc())
        .offset(offset)
        .limit(limit)
        .all()
    )
    return jsonify([_sale_json(s) for s in sales])


@api_bp.route("/v1/sales", methods=("POST",))
@require_api_token
def create_sale_api_v1():
    return _create_sale_api(require_operation_id=True)


def _create_sale_api(require_operation_id):
    data = request.get_json(silent=True)
    if not isinstance(data, dict):
        return jsonify({"error": "Request body must be a JSON object."}), 400

    operation_id = str(data.get("operation_id") or "").strip()
    if require_operation_id and not operation_id:
        return jsonify({"error": "operation_id is required for offline-safe sale creation."}), 400
    if operation_id and (len(operation_id) < 8 or len(operation_id) > 64):
        return jsonify({"error": "operation_id must be between 8 and 64 characters."}), 400

    # Serialize concurrent retries before checking/creating the idempotency record.
    if operation_id:
        _lock_mobile_operation(operation_id)
    # If the phone is retrying an operation whose response was lost, return the
    # original response instead of creating a second sale.
    if operation_id:
        existing = MobileOperation.query.filter_by(
            user_id=g.api_user.id,
            operation_id=operation_id,
        ).first()
        if existing:
            return jsonify(existing.response_json if isinstance(existing.response_json, dict) else json.loads(existing.response_json)), existing.response_code

    sale_type = str(data.get('sale_type') or 'preorder').strip().lower()
    raw_items = data.get('items') or []
    if not isinstance(raw_items, list):
        return jsonify({'error': 'Sale items must be a list.'}), 400
    line_items = []
    for line in raw_items:
        if not isinstance(line, dict):
            return jsonify({'error': 'Each sale item must be an object.'}), 400
        try:
            qty_value = Decimal(str(line['qty']))
            if (
                not qty_value.is_finite()
                or qty_value != qty_value.to_integral_value()
                or qty_value < 1
                or qty_value > 2147483647
            ):
                raise ValueError('Quantity must be a whole number between 1 and 2,147,483,647.')
            unit_price = Decimal(str(line['unit_price']))
            if (
                not unit_price.is_finite()
                or unit_price < 0
                or unit_price > Decimal('9999999999.99')
                or unit_price.quantize(Decimal('0.01')) != unit_price
            ):
                raise ValueError('Selling price must be a valid amount with no more than two decimal places.')
            item = {
                'qty': int(qty_value),
                'unit_price': unit_price,
                'variant_note': str(line.get('variant_note') or '').strip() or None,
                'shared_space_eligible': line.get('shared_space_eligible') is True and sale_type == 'preorder',
            }
            if item['variant_note'] and len(item['variant_note']) > 255:
                raise ValueError('Variant note must be 255 characters or fewer.')
            if line.get('product_id') is not None:
                product_id_value = Decimal(str(line['product_id']))
                if (
                    not product_id_value.is_finite()
                    or product_id_value != product_id_value.to_integral_value()
                    or product_id_value < 1
                    or product_id_value > 2147483647
                ):
                    raise ValueError('Choose a valid product.')
                item['product_id'] = int(product_id_value)
            else:
                if sale_type != 'preorder':
                    return jsonify({'error': 'Custom items are only allowed on preorder sales.'}), 400
                custom_name = str(line.get('custom_product_name') or '').strip()
                if not custom_name or len(custom_name) > 255:
                    raise ValueError('Custom preorder product name is required and must be 255 characters or fewer.')
                item.update({
                    'custom_product_name': custom_name,
                    'custom_product_description': str(line.get('custom_product_description') or '').strip(),
                })
                custom_fields = (
                    ('custom_supplier_cost', Decimal('9999999999.99'), False, 2),
                    ('custom_length_cm', Decimal('99999999.99'), True, 2),
                    ('custom_width_cm', Decimal('99999999.99'), True, 2),
                    ('custom_height_cm', Decimal('99999999.99'), True, 2),
                    ('custom_actual_weight_kg', Decimal('9999999.999'), True, 3),
                )
                for field, maximum, positive, scale in custom_fields:
                    value = Decimal(str(line[field]))
                    if (
                        not value.is_finite()
                        or value < 0
                        or value > maximum
                        or (positive and value <= 0)
                        or value.quantize(Decimal(1).scaleb(-scale)) != value
                    ):
                        raise ValueError(f'{field.replace("_", " ").capitalize()} is outside the supported range.')
                    item[field] = value
            line_items.append(item)
        except (KeyError, TypeError, ValueError, InvalidOperation):
            return jsonify({'error': 'Each item needs a valid quantity and selling price; custom preorder items also need a valid name, supplier cost, dimensions and actual weight.'}), 400

    try:
        # create_sale(commit=False) keeps the sale, stock deductions, audit rows,
        # and idempotency record in one database transaction.
        customer_name = str(data.get("customer_name") or "").strip()
        customer_phone = str(data.get("customer_phone") or "").strip()
        customer_address = str(data.get("customer_address") or "").strip()
        customer_city = str(data.get("customer_city") or "").strip()
        customer_state = str(data.get("customer_state") or "").strip()
        if len(customer_name) > 255 or len(customer_phone) > 50 or len(customer_city) > 100 or len(customer_state) > 100:
            raise SaleValidationError("Customer name, phone, city or state exceeds its supported length.")
        customer_account = _customer_account_for_sale(
            customer_name, customer_phone, customer_address, customer_city, customer_state,
        )
        sale = create_sale(
            customer_name=customer_name,
            customer_phone=customer_phone,
            customer_address=customer_address,
            customer_city=customer_city,
            customer_state=customer_state,
            payment_status=str(data.get("payment_status") or "Paid"),
            notes=str(data.get("notes") or "").strip(),
            line_items=line_items,
            commit=False,
            sale_type=sale_type,
            client_operation_id=operation_id or None,
        )
        sale.customer = customer_account

        db.session.flush()
        # A sale explicitly created as Paid is a full-payment transaction.
        # Pending orders remain unpaid and can enter the installment ledger later.
        if (sale.payment_status or "").lower() == "paid" and not sale.payments:
            db.session.add(SalePayment(
                sale=sale, amount=Decimal(str(sale.subtotal_amount or 0)),
                received_at=datetime.utcnow(), transaction_reference=f"SALE-{sale.order_id or sale.id}",
                payment_method="sale_creation", verified_at=datetime.utcnow(),
                verified_by_user_id=g.api_user.id, created_by_user_id=g.api_user.id,
            ))
            db.session.flush()
        payload = _sale_json(sale)
        if operation_id:
            db.session.add(MobileOperation(
                user_id=g.api_user.id,
                operation_id=operation_id,
                operation_type="create_sale",
                status="completed",
                response_code=201,
                response_json=payload,
                completed_at=datetime.utcnow(),
            ))
        db.session.commit()
        return jsonify(payload), 201
    except SaleValidationError as e:
        db.session.rollback()
        return jsonify({"error": str(e)}), 400
    except Exception:
        db.session.rollback()
        raise



# ---------------------------------------------------------------------------
# PAY SMALL SMALL — verified product-payment ledger (shipping stays separate)
# ---------------------------------------------------------------------------
def _payment_totals(sale):
    # A voided payment remains in the immutable history but never contributes
    # to the amount received or the outstanding product balance.
    paid = sum((p.amount or Decimal("0")) for p in sale.payments if not p.voided_at)
    total = Decimal(str(sale.subtotal_amount or 0))
    return paid, max(Decimal("0"), total - paid)


def _payment_json(payment):
    return {
        "id": payment.id, "sale_id": payment.sale_id, "amount": float(payment.amount),
        "received_at": payment.received_at.isoformat(), "transaction_reference": payment.transaction_reference,
        "session_id": payment.session_id, "payment_method": payment.payment_method,
        "verified_at": payment.verified_at.isoformat(), "verified_by": payment.verified_by.username if payment.verified_by else None,
        "is_legacy": bool(payment.is_legacy),
        "voided_at": payment.voided_at.isoformat() if payment.voided_at else None,
        "voided_by": payment.voided_by.username if payment.voided_by else None,
        "void_reason": payment.void_reason,
    }


def _first_payment_minimum(sale):
    """Minimum preorder deposit: supplier cost plus packing cost, never freight.

    Values are snapshotted on each sale line. Legacy rows fall back to the
    product's current supplier cost and, where available, the saved line weight
    multiplied by the current per-kg packing rate.
    """
    if getattr(sale, "is_stock_sale", False):
        return Decimal("0")

    total = Decimal("0")
    for item in sale.items:
        qty = int(item.qty or 0)
        product = getattr(item, "product", None)
        supplier_unit_cost = getattr(item, "supplier_cost", None)
        if supplier_unit_cost is None and product is not None:
            supplier_unit_cost = getattr(product, "supplier_cost", None)
        # Older sales predate supplier-cost snapshots; use the recorded cost
        # snapshot as the safest historical fallback.
        if supplier_unit_cost is None:
            supplier_unit_cost = getattr(item, "unit_cost", None)
        line_supplier_cost = Decimal(str(supplier_unit_cost or 0)) * qty

        packing_cost = getattr(item, "packing_cost", None)
        if packing_cost is None:
            weight = getattr(item, "line_weight_kg", None)
            if weight is not None:
                try:
                    packing_rate = Decimal(str(get_rate_per_kg()))
                except Exception:
                    # Older sales may have no saved packing snapshot. Their
                    # product/rate/settings records can also be incomplete or
                    # inaccessible, so this compatibility fallback must never
                    # make the payment screen unavailable. New sales use the
                    # immutable packing_cost snapshot above.
                    current_app.logger.warning(
                        "Pay Small Small legacy packing rate unavailable for sale %s item %s",
                        getattr(sale, "id", None), getattr(item, "id", None),
                        exc_info=True,
                    )
                    packing_rate = Decimal("0")
                packing_cost = Decimal(str(weight or 0)) * packing_rate
            else:
                packing_cost = Decimal("0")
        total += line_supplier_cost + Decimal(str(packing_cost or 0))

    if total <= 0:
        return Decimal("0")
    return (total / Decimal("1000")).quantize(Decimal("1"), rounding=ROUND_HALF_UP) * Decimal("1000")


@api_bp.route("/v1/sales/<int:sale_id>/payments", methods=("GET",))
@require_api_token
def mobile_sale_payments(sale_id):
    sale = Sale.query.get_or_404(sale_id)
    paid, balance = _payment_totals(sale)
    return jsonify({
        "sale_id": sale.id, "order_id": sale.order_id, "total": float(sale.subtotal_amount or 0),
        "amount_paid": float(paid), "outstanding": float(balance),
        "minimum_first_payment": float(_first_payment_minimum(sale)) if paid <= 0 else None,
        "payments": [_payment_json(p) for p in sale.payments],
    })


@api_bp.route("/v1/sales/<int:sale_id>/payments", methods=("POST",))
@limiter.limit("30 per minute")
@require_api_token
def mobile_record_sale_payment(sale_id):
    data = request.get_json(silent=True) or {}
    sale = Sale.query.filter_by(id=sale_id).with_for_update().first_or_404()
    if sale.is_stock_sale or sale.order_status == "Cancelled" or sale.payment_status == "Refunded":
        return jsonify({"error": "Installment payments are only available for active preorder sales."}), 400
    if data.get("verification_confirmed") is not True:
        return jsonify({"error": "Confirm that the bank transfer has been checked before recording it."}), 400
    try:
        amount = Decimal(str(data.get("amount")))
    except (InvalidOperation, TypeError, ValueError):
        return jsonify({"error": "Enter a valid payment amount."}), 400
    if not amount.is_finite() or amount <= 0 or amount.quantize(Decimal("0.01")) != amount:
        return jsonify({"error": "Payment must be a positive amount with no more than two decimal places."}), 400
    reference = str(data.get("transaction_reference") or "").strip()
    session_id = str(data.get("session_id") or "").strip() or None
    if not reference or len(reference) > 160:
        return jsonify({"error": "Enter the bank transaction reference."}), 400
    if session_id and len(session_id) > 160:
        return jsonify({"error": "Session ID is too long."}), 400
    duplicate = SalePayment.query.filter(
        db.or_(SalePayment.transaction_reference == reference,
               SalePayment.session_id == session_id if session_id else db.false())
    ).first()
    if duplicate:
        if duplicate.sale_id == sale.id and duplicate.amount == amount:
            paid, balance = _payment_totals(sale)
            return jsonify({"payment": _payment_json(duplicate), "amount_paid": float(paid), "outstanding": float(balance), "duplicate": True})
        return jsonify({"error": "This transaction reference or session ID has already been used."}), 409
    paid, balance = _payment_totals(sale)
    if sum(1 for p in sale.payments if not p.voided_at) >= 3:
        return jsonify({"error": "This order has reached the maximum of three active payment stages: the first payment and up to two further settlements."}), 400
    # Overpayment is accepted. Any amount above this sale's remaining product
    # balance is transferred to the customer's independent deposit ledger.
    overpayment = max(Decimal("0"), amount - balance)
    if overpayment > 0 and sale.customer is None and not (sale.customer_name or "").strip():
        return jsonify({"error": "A customer name is required to retain an overpayment as customer deposit."}), 400
    if paid <= 0:
        minimum = _first_payment_minimum(sale)
        if amount < minimum:
            return jsonify({"error": f"The first payment must be at least ₦{minimum:,.0f}."}), 400
    now = datetime.utcnow()
    payment = SalePayment(
        sale_id=sale.id, amount=amount, received_at=now, transaction_reference=reference,
        session_id=session_id, payment_method="bank_transfer", verified_at=now,
        verified_by_user_id=g.api_user.id, created_by_user_id=g.api_user.id,
        notes=str(data.get("notes") or "").strip()[:500] or None,
    )
    db.session.add(payment)
    db.session.flush()
    paid += amount
    balance = max(Decimal("0"), balance - amount)
    sale.payment_status = "Paid" if balance <= 0 else "Partially Paid"
    if overpayment > 0:
        customer = sale.customer or _customer_account_for_sale(
            sale.customer_name, sale.customer_phone, sale.customer_address,
            sale.customer_city, sale.customer_state,
        )
        if customer is not None:
            sale.customer = customer
            db.session.add(CustomerLedgerEntry(
                customer_id=customer.id,
                entry_type="deposit",
                amount=overpayment,
                reference=f"SALE-OVERPAY-{sale.id}-{payment.id}",
                payment_method="bank_transfer",
                notes=f"Overpayment from sale {sale.order_id or sale.id}",
                created_by_user_id=g.api_user.id,
            ))
    record_audit("sale.payment.verified", target_type="sale", target_id=sale.id,
        details={"payment_id": payment.id, "amount": str(amount), "reference": reference,
                 "outstanding": str(balance), "customer_deposit_added": str(overpayment)},
        user=g.api_user)
    try:
        db.session.commit()
    except Exception:
        db.session.rollback()
        raise
    return jsonify({"payment": _payment_json(payment), "amount_paid": float(paid),
                    "outstanding": float(balance), "payment_status": sale.payment_status,
                    "customer_deposit_added": float(overpayment)}), 201


@api_bp.route("/v1/sales/<int:sale_id>/payments/<int:payment_id>/void", methods=("POST",))
@require_api_token
@require_admin_api
def mobile_void_sale_payment(sale_id, payment_id):
    """Void an incorrectly recorded payment without deleting its audit history."""
    data = request.get_json(silent=True) or {}
    reason = str(data.get("reason") or "").strip()
    if len(reason) < 10 or len(reason) > 500:
        return jsonify({"error": "Enter a correction reason between 10 and 500 characters."}), 400
    sale = Sale.query.filter_by(id=sale_id).with_for_update().first_or_404()
    payment = SalePayment.query.filter_by(id=payment_id, sale_id=sale.id).with_for_update().first_or_404()
    if payment.voided_at:
        return jsonify({"error": "This payment has already been voided.", "payment": _payment_json(payment)}), 409

    payment.voided_at = datetime.utcnow()
    payment.voided_by_user_id = g.api_user.id
    payment.void_reason = reason
    # If this payment created an overpayment deposit, void that linked ledger
    # entry as part of the same transaction. Otherwise a reversed bank receipt
    # would leave spendable customer credit behind.
    deposit_reference = f"SALE-OVERPAY-{sale.id}-{payment.id}"
    overpayment_deposit = CustomerLedgerEntry.query.filter_by(
        reference=deposit_reference, customer_id=sale.customer_id,
    ).with_for_update().first() if sale.customer_id else None
    if overpayment_deposit is not None and overpayment_deposit.voided_at is None:
        overpayment_deposit.voided_at = payment.voided_at
        overpayment_deposit.voided_by_user_id = g.api_user.id
        overpayment_deposit.void_reason = f"Linked sale payment voided: {reason}"
    paid, balance = _payment_totals(sale)
    sale.payment_status = "Paid" if balance <= 0 else ("Partially Paid" if paid > 0 else "Pending")
    record_audit(
        "sale.payment.voided", target_type="sale", target_id=sale.id,
        details={"payment_id": payment.id, "amount": str(payment.amount),
                 "reason": reason, "amount_paid_after": str(paid),
                 "outstanding_after": str(balance),
                 "customer_deposit_voided": bool(overpayment_deposit and overpayment_deposit.voided_at)},
        user=g.api_user,
    )
    db.session.commit()
    return jsonify({"payment": _payment_json(payment), "amount_paid": float(paid),
                    "outstanding": float(balance), "payment_status": sale.payment_status})


@api_bp.route("/v1/batches/<int:batch_id>/payment-reminders", methods=("GET",))
@require_api_token
def mobile_batch_payment_reminders(batch_id):
    from app.services.payments import build_batch_payment_reminders, PaymentError
    batch = ShipmentBatch.query.get_or_404(batch_id)
    try:
        return jsonify(build_batch_payment_reminders(batch))
    except PaymentError as exc:
        return jsonify({"error": str(exc)}), 400


# ---------------------------------------------------------------------------
# Complete website-parity mobile endpoints
# ---------------------------------------------------------------------------
def _lock_mobile_operation(operation_id):
    """Serialize concurrent retries of the same mobile operation on PostgreSQL."""
    if not operation_id:
        return
    if db.engine.dialect.name == "postgresql":
        db.session.execute(
            sa_text("SELECT pg_advisory_xact_lock(hashtextextended(:operation_key, 0))"),
            {"operation_key": f"{g.api_user.id}:{operation_id}"},
        )


def _mobile_operation(data):
    op = str((data or {}).get("operation_id") or "").strip()
    if op and not 8 <= len(op) <= 64:
        raise ValueError("operation_id must be between 8 and 64 characters.")
    if not op:
        op = secrets.token_hex(16)
    _lock_mobile_operation(op)
    existing = MobileOperation.query.filter_by(user_id=g.api_user.id, operation_id=op).first()
    return op, existing


def _mobile_finish(op, kind, status, payload):
    # Offline-first writes carry this marker from the mobile queue. Once the
    # server successfully commits the queued operation, notify that same user
    # so they know the offline change has reached the server.
    request_data = request.get_json(silent=True) or {}
    offline_origin = bool(request_data.get("offline_origin"))

    db.session.add(MobileOperation(
        user_id=g.api_user.id,
        operation_id=op,
        operation_type=kind,
        status="completed",
        response_code=status,
        response_json=payload,
        completed_at=datetime.utcnow(),
    ))

    if offline_origin and status < 400:
        queue_user_notification(
            g.api_user.id,
            event_type="offline_sync_complete",
            title="Offline changes synced",
            body="Your offline change has been successfully synced.",
            data={
                "type": "offline_sync_complete",
                "sound": "scanner_beep",
                "operation_id": op,
                "operation_type": kind,
            },
        )

    db.session.commit()

    try:
        flush_outbox()
    except Exception:
        # Business writes must never fail because Firebase is unavailable.
        pass

    return jsonify(payload), status


def _mobile_replay(existing):
    return jsonify(existing.response_json if isinstance(existing.response_json, dict) else json.loads(existing.response_json)), existing.response_code


@api_bp.route("/v1/auth/change-password", methods=("POST",))
@limiter.limit("5 per hour")
@require_api_token
def mobile_change_password():
    data = request.get_json(silent=True) or {}
    if not check_password_hash(g.api_user.password_hash, str(data.get("current_password") or "")):
        return jsonify({"error": "Current password is incorrect."}), 400
    new = str(data.get("new_password") or "")
    if len(new) < 8:
        return jsonify({"error": "New password must be at least 8 characters."}), 400
    g.api_user.password_hash = generate_password_hash(new)
    # Rotate the API session and keep only its digest at rest. The raw token
    # is returned once so the current device can continue without re-login.
    new_token, new_session = _issue_api_session(
        g.api_user,
        getattr(g, "api_session", None).device_id if getattr(g, "api_session", None) else None,
        getattr(g, "api_session", None).device_name if getattr(g, "api_session", None) else "Mobile device",
    )
    _revoke_user_api_sessions(g.api_user.id, except_session_id=new_session.id)
    g.api_user.api_token = None
    g.api_user.api_last_activity_at = None
    g.api_user.biometric_credential_hash = None
    record_audit(
        "password.change",
        target_type="user",
        target_id=g.api_user.id,
        details={"source": "api"},
        user=g.api_user,
    )
    db.session.commit()
    return jsonify({"ok": True, "token": new_token, "session_id": new_session.id})


@api_bp.route("/v1/auth/change-username", methods=("POST",))
@limiter.limit("10 per hour")
@require_api_token
def mobile_change_username():
    data = request.get_json(silent=True) or {}
    new_username = str(data.get("new_username") or "").strip()
    if not new_username:
        return jsonify({"error": "Enter a new username."}), 400
    if User.query.filter(User.username == new_username, User.id != g.api_user.id).first():
        return jsonify({"error": "Username already exists."}), 400
    old_username = g.api_user.username
    g.api_user.username = new_username
    record_audit(
        "username.change",
        target_type="user",
        target_id=g.api_user.id,
        details={"from": old_username, "to": new_username, "source": "api"},
        user=g.api_user,
    )
    db.session.commit()
    return jsonify({"id": g.api_user.id, "username": g.api_user.username})


@api_bp.route("/v1/auth/logout", methods=("POST",))
@require_api_token
def mobile_logout():
    user = g.api_user
    record_audit(
        "logout",
        target_type="user",
        target_id=user.id,
        details={"source": "api"},
        user=user,
    )
    if getattr(g, "api_session", None) is not None:
        g.api_session.revoked_at = datetime.utcnow()
    else:
        user.api_token = None
        user.api_last_activity_at = None
    db.session.commit()
    return jsonify({"ok": True})


@api_bp.route("/v1/stock/adjust", methods=("POST",))
@require_api_token
def mobile_stock_adjust():
    data = request.get_json(silent=True) or {}
    try:
        op, existing = _mobile_operation(data)
        if existing: return _mobile_replay(existing)
        product = (
            Product.query
            .filter_by(id=int(data["product_id"]))
            .with_for_update()
            .first()
        )
        if not product: raise ValueError("Product not found.")
        change = int(data["change_qty"])
        if change == 0 or product.stock + change < 0: raise ValueError("Invalid stock adjustment.")
        reason = str(data.get("reason") or "Manual adjustment")
        if change < 0:
            lots = (
                InventoryLot.query.filter_by(product_id=product.id)
                .filter(InventoryLot.remaining_quantity > 0)
                .order_by(InventoryLot.sale_ready_at.asc(), InventoryLot.id.asc())
                .with_for_update().all()
            )
            layered_qty = sum(lot.remaining_quantity for lot in lots)
            legacy_qty = max(0, product.stock - layered_qty)
            remaining_to_remove = max(0, -change - legacy_qty)
            for lot in lots:
                if remaining_to_remove <= 0:
                    break
                take = min(remaining_to_remove, lot.remaining_quantity)
                if take <= 0:
                    continue
                lot.remaining_quantity -= take
                db.session.add(InventoryLotAdjustment(
                    inventory_lot_id=lot.id, product_id=product.id,
                    quantity_removed=take, unit_cost_snapshot=lot.unit_cost,
                    reason=reason, created_by_user_id=g.api_user.id,
                ))
                remaining_to_remove -= take
            if remaining_to_remove:
                raise ValueError("Stock layers do not reconcile with the available quantity. Reconcile inventory before adjusting.")
        product.stock += change
        refresh_product_inventory_cost(product)
        db.session.add(StockLog(product_id=product.id, change_qty=change, reason=reason))
        # Same audit event the website records, so a mobile stock adjustment is
        # audited and notifies the other users exactly like a web one.
        record_audit(
            "stock.adjust",
            target_type="product",
            target_id=product.id,
            details={"change_qty": change, "reason": reason, "source": "api"},
            user=g.api_user,
        )
        payload = _product_json(product)
        return _mobile_finish(op, "stock_adjust", 200, payload)
    except (ValueError, TypeError, KeyError) as e:
        db.session.rollback(); return jsonify({"error": str(e)}), 400


@api_bp.route("/v1/stock-log", methods=("GET",))
@require_api_token
def mobile_stock_log():
    rows = StockLog.query.order_by(StockLog.id.desc()).limit(2000).all()
    return jsonify([_stock_log_json(x) for x in rows])


@api_bp.route("/v1/products/cost-calculator", methods=("POST",))
@require_api_token
@require_admin_api
def mobile_product_cost_calculator():
    """Calculate true unit landed cost and suggested selling price using Oma's
    existing inbound shipping formulas. This endpoint never changes inventory."""
    data = request.get_json(silent=True) or {}
    try:
        supplier_cost = Decimal(str(data.get("cost") or data.get("supplier_cost") or "0"))
        length = Decimal(str(data.get("length_cm") or "0"))
        width = Decimal(str(data.get("width_cm") or "0"))
        height = Decimal(str(data.get("height_cm") or "0"))
        actual_weight = Decimal(str(data.get("actual_weight_kg") or "0"))
        markup = Decimal(str(data.get("markup_percent") or "0"))
        target_raw = data.get("target_margin_percent")
        target_margin = Decimal(str(target_raw)) if target_raw not in (None, "") else None
        mode = str(data.get("mode") or "sea").lower()

        numeric_values = {
            "supplier cost": supplier_cost,
            "length": length,
            "width": width,
            "height": height,
            "actual weight": actual_weight,
            "markup": markup,
        }
        if target_margin is not None:
            numeric_values["target margin"] = target_margin
        if any(not value.is_finite() for value in numeric_values.values()):
            raise ValueError("Enter finite numeric values for cost, dimensions, weight and pricing.")
        if (
            supplier_cost < 0 or supplier_cost > Decimal("9999999999.99")
            or length < 0 or length > Decimal("9999.99")
            or width < 0 or width > Decimal("9999.99")
            or height < 0 or height > Decimal("9999.99")
            or actual_weight < 0 or actual_weight > Decimal("9999999.999")
            or markup < 0 or markup > Decimal("999999.99")
        ):
            raise ValueError("Cost, dimensions, weight or markup exceed the supported range.")
        if target_margin is not None and (target_margin < 0 or target_margin >= 100):
            raise ValueError("Target margin must be at least 0% and less than 100%.")
        # Match the precision persisted by Product so the calculator preview
        # and saved catalogue pricing cannot diverge after database rounding.
        supplier_cost = supplier_cost.quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
        length = length.quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
        width = width.quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
        height = height.quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
        actual_weight = actual_weight.quantize(Decimal("0.001"), rounding=ROUND_HALF_UP)
        markup = markup.quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
        if target_margin is not None:
            target_margin = target_margin.quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
        if mode not in {"sea", "air", "air_express"}:
            raise ValueError("Shipping mode must be Sea, Normal Air, or Express Air.")

        cbm = (length * width * height) / Decimal("1000000")
        if mode == "sea" and cbm <= 0:
            raise ValueError("Valid product dimensions are required for Sea shipping.")
        if actual_weight <= 0:
            raise ValueError("True product weight (kg) is required for shipping and Sea packing.")
        rate_month = datetime.now(ZoneInfo("Africa/Lagos")).date()
        volume_rate = (
            get_rate_for_month(rate_month)
            if mode == "sea"
            else get_air_rate_for_month(rate_month, rate_type=("express" if mode == "air_express" else "normal"))
        )
        if volume_rate is None:
            raise RateMissingError("No shipping rate is configured for this month.")
        packing_rate = get_rate_per_kg() if mode == "sea" else Decimal("0")
        # Sea freight is CBM plus its separate packing charge. Both air modes
        # use true product weight only and never add packing or volumetric kg.
        volume_charge = (cbm if mode == "sea" else actual_weight) * volume_rate
        weight_charge = actual_weight * packing_rate if mode == "sea" else Decimal("0")
        shipping = volume_charge + weight_charge
        landed = supplier_cost + shipping
        if target_margin is not None:
            selling = landed / (Decimal("1") - target_margin / Decimal("100"))
            pricing_method = "target_margin"
        else:
            selling = landed * (Decimal("1") + markup / Decimal("100"))
            pricing_method = "markup"
        if (
            shipping > Decimal("9999999999.99")
            or landed > Decimal("9999999999.99")
            or selling > Decimal("9999999999.99")
        ):
            raise ValueError("Calculated cost or selling price exceeds the supported product amount range.")
        gross_profit = selling - landed
        gross_margin = (gross_profit / selling * Decimal("100")) if selling else Decimal("0")

        return jsonify({
            "mode": mode,
            "mode_label": ("Express Air" if mode == "air_express" else ("Normal Air" if mode == "air" else "Sea")),
            "supplier_cost": float(supplier_cost),
            "cbm": float(cbm),
            "actual_weight_kg": float(actual_weight),
            "volume_rate": float(volume_rate),
            "packing_rate_per_kg": float(packing_rate),
            "volume_shipping_cost": float(volume_charge),
            "weight_shipping_cost": float(weight_charge),
            "shipping_cost": float(shipping),
            "landed_cost": float(landed),
            "pricing_method": pricing_method,
            "markup_percent": float(markup),
            "target_margin_percent": float(target_margin) if target_margin is not None else None,
            "selling_price": float(selling),
            "gross_profit": float(gross_profit),
            "gross_margin_percent": float(gross_margin),
            "break_even_price": float(landed),
        })
    except (ValueError, TypeError, InvalidOperation, RateMissingError) as e:
        return jsonify({"error": str(e)}), 400


@api_bp.route("/v1/products", methods=("POST",))
@require_api_token
def mobile_create_product():
    data = request.get_json(silent=True) or {}
    try:
        op, existing = _mobile_operation(data)
        if existing: return _mobile_replay(existing)
        name = str(data.get("name") or "").strip()
        if not name: raise ValueError("Product name is required.")
        if not g.api_user.is_admin and any(key in data for key in ("cost", "landed_cost", "supplier_cost", "inbound_shipping_cost", "target_margin_percent")):
            raise ValueError("Only an admin can set internal product costs.")
        barcode = str(data.get("barcode") or "").strip() or None
        if barcode and len(barcode) > 128:
            raise ValueError("Supplier barcode cannot exceed 128 characters.")
        if len(name) > 255:
            raise ValueError("Product name must be 255 characters or fewer.")

        def product_decimal(field, fallback="0", maximum=Decimal("9999999999.99"), places=2):
            raw = data.get(field, fallback)
            if raw in (None, ""):
                raw = fallback
            return _validated_api_decimal(
                raw, field.replace("_", " ").title(),
                minimum=Decimal("0"), maximum=maximum, decimal_places=places,
            )

        cost = product_decimal("cost", data.get("landed_cost") or "0")
        supplier_cost = product_decimal("supplier_cost", data.get("cost") or "0")
        inbound_shipping_cost = product_decimal("inbound_shipping_cost")
        markup = product_decimal("markup_percent", maximum=Decimal("999999.99"))
        target_margin = (
            product_decimal("target_margin_percent", maximum=Decimal("99.99"))
            if data.get("target_margin_percent") not in (None, "") else None
        )
        selling_price = product_decimal("selling_price")
        dimensions = {}
        for field in ("length_cm", "width_cm", "height_cm"):
            dimensions[field] = (
                product_decimal(field, maximum=Decimal("9999.99"))
                if data.get(field) not in (None, "") else None
            )
        actual_weight = (
            product_decimal("actual_weight_kg", maximum=Decimal("9999999.999"), places=3)
            if data.get("actual_weight_kg") not in (None, "") else None
        )
        try:
            stock_decimal = Decimal(str(data.get("stock") or "0"))
            if (
                not stock_decimal.is_finite()
                or stock_decimal != stock_decimal.to_integral_value()
                or stock_decimal < 0 or stock_decimal > 2147483647
            ):
                raise ValueError
            stock = int(stock_decimal)
        except (InvalidOperation, TypeError, ValueError):
            raise ValueError("Stock must be a whole number between 0 and 2,147,483,647.")

        p = Product(
            name=name, sku=None, barcode=barcode,
            cost=cost, supplier_cost=supplier_cost,
            inbound_shipping_cost=inbound_shipping_cost,
            markup_percent=markup, target_margin_percent=target_margin,
            selling_price=selling_price,
            length_cm=dimensions["length_cm"], width_cm=dimensions["width_cm"],
            height_cm=dimensions["height_cm"], actual_weight_kg=actual_weight,
            stock=stock,
        )
        if p.target_margin_percent is not None and (p.target_margin_percent < 0 or p.target_margin_percent >= 100):
            raise ValueError("Target margin must be at least 0% and less than 100%.")
        if p.stock < 0: raise ValueError("Stock cannot be negative.")
        db.session.add(p); db.session.flush()
        ensure_product_sku(p)
        record_audit("product.create", target_type="product", target_id=p.id,
                     details={"name": p.name, "source": "api"}, user=g.api_user)
        return _mobile_finish(op, "create_product", 201, _product_json(p))
    except (ValueError, TypeError, InvalidOperation) as e:
        db.session.rollback(); return jsonify({"error": str(e)}), 400


@api_bp.route("/v1/products/<int:product_id>", methods=("PUT", "PATCH"))
@require_api_token
def mobile_update_product(product_id):
    data = request.get_json(silent=True) or {}
    try:
        op, existing = _mobile_operation(data)
        if existing: return _mobile_replay(existing)
        p = Product.query.get_or_404(product_id)
        numeric_fields = {
            "cost", "supplier_cost", "inbound_shipping_cost",
            "markup_percent", "target_margin_percent", "selling_price",
            "length_cm", "width_cm", "height_cm", "actual_weight_kg",
        }
        cost_fields = {"cost", "supplier_cost", "inbound_shipping_cost", "selling_price"}
        from app.models import InventoryLot
        has_lot_history = InventoryLot.query.filter_by(product_id=p.id).first() is not None
        if has_lot_history:
            # Rebuild the catalogue aggregate from authoritative remaining lots
            # before displaying, comparing or recalculating any product pricing.
            from app.services.stock_costing import refresh_product_inventory_cost
            refresh_product_inventory_cost(p)
            changed_cost_fields = []
            for field in cost_fields.intersection(data):
                incoming = Decimal(str(data[field] if data[field] not in (None, "") else 0))
                current = Decimal(str(getattr(p, field) or 0))
                if incoming != current:
                    changed_cost_fields.append(field)
            if changed_cost_fields:
                raise ValueError(
                    "This product has stock-intake lot history. Supplier cost, inbound shipping, "
                    "landed cost and selling price are controlled by its inventory lots; edit "
                    "the stock purchase or pricing margin instead."
                )
        if not g.api_user.is_admin and {"cost", "supplier_cost", "inbound_shipping_cost", "target_margin_percent"}.intersection(data):
            raise ValueError("Only an admin can change internal product costs.")
        barcode = str(data.get("barcode") or "").strip() if "barcode" in data else p.barcode
        if "barcode" in data and not barcode and p.barcode:
            raise ValueError("A supplier barcode cannot be removed. Replace it with another barcode instead.")
        if barcode and len(barcode) > 128:
            raise ValueError("Supplier barcode cannot exceed 128 characters.")
        for f in ("name", *numeric_fields):
            if f not in data:
                continue
            value = data[f]
            if f == "name":
                value = str(value or "").strip()
                if not value or len(value) > 255:
                    raise ValueError("Product name is required and must be 255 characters or fewer.")
            elif f == "sku":
                value = str(value or "").strip() or None
                if value is not None and len(value) > 100:
                    raise ValueError("SKU must be 100 characters or fewer.")
            elif f in numeric_fields:
                # Optional numeric fields may arrive as an empty string when
                # the client is only changing product media/details.
                if f == "target_margin_percent" and (value is None or (isinstance(value, str) and not value.strip())):
                    value = None
                elif value is None or (isinstance(value, str) and not value.strip()):
                    value = Decimal("0")
                else:
                    limits = {
                        "cost": (Decimal("9999999999.99"), 2),
                        "supplier_cost": (Decimal("9999999999.99"), 2),
                        "inbound_shipping_cost": (Decimal("9999999999.99"), 2),
                        "markup_percent": (Decimal("999999.99"), 2),
                        "target_margin_percent": (Decimal("99.99"), 2),
                        "selling_price": (Decimal("9999999999.99"), 2),
                        "length_cm": (Decimal("9999.99"), 2),
                        "width_cm": (Decimal("9999.99"), 2),
                        "height_cm": (Decimal("9999.99"), 2),
                        "actual_weight_kg": (Decimal("9999999.999"), 3),
                    }
                    maximum, places = limits[f]
                    value = _validated_api_decimal(
                        value, f.replace("_", " ").title(),
                        minimum=Decimal("0"), maximum=maximum, decimal_places=places,
                    )
                if f == "target_margin_percent" and value is not None and (value < 0 or value >= 100):
                    raise ValueError("Target margin must be at least 0% and less than 100%.")
            setattr(p, f, value)
        if "barcode" in data and barcode:
            replace_with_supplier_barcode(p, barcode)
        if ({"target_margin_percent", "markup_percent"} & set(data)) and "selling_price" not in data:
            cost = Decimal(str(p.cost or 0))
            margin = Decimal(str(p.target_margin_percent)) if p.target_margin_percent is not None else None
            markup = Decimal(str(p.markup_percent or 0))
            if margin is not None and Decimal("0") <= margin < Decimal("100"):
                calculated_price = (
                    cost / (Decimal("1") - margin / Decimal("100"))
                ).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
            elif markup > 0:
                calculated_price = (
                    cost * (Decimal("1") + markup / Decimal("100"))
                ).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
            else:
                calculated_price = None
            if calculated_price is not None:
                if calculated_price > Decimal("9999999999.99"):
                    raise ValueError("Calculated selling price exceeds the supported product amount range.")
                p.selling_price = calculated_price
        record_audit("product.update", target_type="product", target_id=p.id,
                     details={"source": "api"}, user=g.api_user)
        return _mobile_finish(op, "update_product", 200, _product_json(p))
    except (ValueError, TypeError, InvalidOperation) as e:
        db.session.rollback(); return jsonify({"error": str(e)}), 400


@api_bp.route("/v1/products/<int:product_id>", methods=("DELETE",))
@require_api_token
def mobile_delete_product(product_id):
    data = request.get_json(silent=True) or {}
    try:
        op, existing = _mobile_operation(data)
        if existing: return _mobile_replay(existing)
        p = Product.query.get_or_404(product_id)
        if p.sale_items or p.stock_logs:
            raise ValueError("A product used in sales or stock history cannot be deleted.")
        if p.stock:
            raise ValueError("A product with stock cannot be deleted. Adjust its stock to zero first.")
        record_audit("product.delete", target_type="product", target_id=p.id,
                     details={"name": p.name, "source": "api"}, user=g.api_user)
        db.session.delete(p)
        return _mobile_finish(op, "delete_product", 200, {"ok": True, "id": product_id})
    except ValueError as e:
        db.session.rollback(); return jsonify({"error": str(e)}), 400


@api_bp.route("/v1/sales/<int:sale_id>", methods=("GET",))
@require_api_token
def mobile_sale_detail(sale_id):
    return jsonify(_sale_json(_sale_query_with_details().filter_by(id=sale_id).first_or_404()))


@api_bp.route("/v1/sales/<int:sale_id>/journey", methods=("GET",))
@require_api_token
def mobile_sale_journey(sale_id):
    sale = _sale_query_with_details().filter_by(id=sale_id).first_or_404()
    data = _journey_json(sale)
    data["manual_stages"] = [
        {"key": key, "label": stage_label(key)}
        for key in manual_stages_for(sale)
    ]
    data["estimated_shipping_sea"] = float(sale.estimated_shipping_sea) if sale.estimated_shipping_sea is not None else None
    data["estimated_shipping_air"] = float(sale.estimated_shipping_air) if sale.estimated_shipping_air is not None else None
    data["batch_transport_mode"] = sale.batch.transport_mode if sale.batch is not None else None
    if sale.batch is not None and sale.batch.status == ShipmentBatch.STATUS_IN_TRANSIT:
        data["next_milestone"] = {"key": "awaiting_clearance", "label": "Awaiting customs clearance"}
    elif sale.batch is not None and not sale.shipping_payment_settled:
        data["next_milestone"] = {"key": "packing", "label": "Packing (after shipping cost is settled)"}
    else:
        data["next_milestone"] = None
    return jsonify(data)


@api_bp.route("/v1/sales/<int:sale_id>/status", methods=("POST",))
@require_api_token
def mobile_sale_status(sale_id):
    data = request.get_json(silent=True) or {}
    try:
        op, existing = _mobile_operation(data)
        if existing: return _mobile_replay(existing)
        sale = Sale.query.get_or_404(sale_id)
        status = data.get("status") or data.get("order_status")
        payment_status = data.get("payment_status")
        if status is None and payment_status is None:
            raise ValueError("Nothing to update.")
        if status is not None:
            status = str(status)
            if status not in {"New", "Packed", "Shipped", "Delivered", "Cancelled"}: raise ValueError("Invalid order status.")
            if status == "Delivered":
                raise ValueError("Mark an order delivered from its Delivery record so the recipient and delivery history are recorded.")
            if sale.order_status == "Cancelled" and status != "Cancelled":
                raise ValueError("A cancelled sale cannot be reopened. Create a new sale instead.")
            if status == "Cancelled" and sale.order_status != "Cancelled" and sale.is_stock_sale:
                # Lock each product before returning inventory so concurrent
                # stock writers cannot race this cancellation.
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
                        db.session.add(StockLog(product_id=product.id, change_qty=item.qty, reason=f"Sale #{sale.id} Cancelled"))
            old_status = sale.order_status
            sale.order_status = status
            record_audit(
                "sale.status",
                target_type="sale",
                target_id=sale.id,
                details={"from": old_status, "to": status, "source": "api"},
                user=g.api_user,
            )
        if payment_status is not None:
            raise ValueError("Payment status is calculated from verified payments. Use Pay Small Small to record or review payments.")
            old_payment = sale.payment_status
            sale.payment_status = payment_status
            record_audit(
                "sale.payment_status",
                target_type="sale",
                target_id=sale.id,
                details={"from": old_payment, "to": payment_status, "source": "api"},
                user=g.api_user,
            )
        return _mobile_finish(op, "sale_status", 200, _sale_json(sale))
    except ValueError as e:
        db.session.rollback(); return jsonify({"error": str(e)}), 400


@api_bp.route("/v1/sales/<int:sale_id>/settle-shipping", methods=("POST",))
@require_api_token
def mobile_settle_shipping(sale_id):
    data = request.get_json(silent=True) or {}
    try:
        op, existing = _mobile_operation(data)
        if existing: return _mobile_replay(existing)
        sale = Sale.query.get_or_404(sale_id)
        if sale.is_stock_sale: raise ValueError("Stocked sales have no shipping to settle.")
        if not sale.batch_id or not sale.batch: raise ValueError("Sale is not in a batch.")
        if sale.batch.status != ShipmentBatch.STATUS_ARRIVED: raise ValueError("Batch must be arrived first.")
        sale.shipping_payment_settled = True
        sale.shipping_payment_settled_at = datetime.utcnow()
        record_audit(
            'shipping.settle', target_type='sale', target_id=sale.id,
            details={'shipping_amount': str(sale.actual_shipping_cost or 0), 'source': 'api'},
            user=g.api_user,
        )
        return _mobile_finish(op, "settle_shipping", 200, _sale_json(sale))
    except ValueError as e:
        db.session.rollback(); return jsonify({"error": str(e)}), 400


@api_bp.route("/v1/sales/<int:sale_id>/arrival-notice", methods=("GET",))
@require_api_token
def mobile_arrival_notice(sale_id):
    """The "your goods have arrived" WhatsApp message for one sale, plus the wa.me link that opens it."""
    from app.services.notifications import build_arrival_notice, NotificationError
    sale = Sale.query.get_or_404(sale_id)
    try:
        return jsonify(build_arrival_notice(sale))
    except NotificationError as e:
        return jsonify({"error": str(e)}), 400



@api_bp.route("/v1/batches/<int:batch_id>/arrival-notices", methods=("GET",))
@require_api_token
def mobile_batch_arrival_notices(batch_id):
    """Return compact WhatsApp notices, one per customer phone, for an arrived batch."""
    from app.services.notifications import build_batch_arrival_notices, NotificationError
    batch = ShipmentBatch.query.get_or_404(batch_id)
    try:
        return jsonify(build_batch_arrival_notices(batch))
    except NotificationError as e:
        return jsonify({"error": str(e)}), 400

@api_bp.route("/v1/sales/<int:sale_id>/invoice.pdf", methods=("GET",))
@require_api_token
def mobile_invoice_pdf(sale_id):
    from app.services.invoices import generate_invoice_pdf
    from flask import send_file
    sale = Sale.query.get_or_404(sale_id)
    pdf = generate_invoice_pdf(sale)
    name = sale.order_id or str(sale.id)
    return send_file(pdf, mimetype="application/pdf", as_attachment=True, download_name=f"invoice-{name}.pdf")


@api_bp.route("/v1/batches", methods=("GET",))
@require_api_token
def mobile_batches():
    rows = (
        ShipmentBatch.query
        .options(selectinload(ShipmentBatch.sales), selectinload(ShipmentBatch.stock_purchases))
        .order_by(ShipmentBatch.id.desc())
        .all()
    )
    return jsonify([_batch_json(x) for x in rows])


@api_bp.route("/v1/batches/<int:batch_id>", methods=("GET",))
@require_api_token
def mobile_batch_detail(batch_id):
    return jsonify(_batch_json(ShipmentBatch.query.options(
        selectinload(ShipmentBatch.sales), selectinload(ShipmentBatch.stock_purchases)
    ).get_or_404(batch_id)))


@api_bp.route("/v1/batches", methods=("POST",))
@require_api_token
def mobile_create_batch():
    data = request.get_json(silent=True) or {}
    try:
        op, existing = _mobile_operation(data)
        if existing:
            return _mobile_replay(existing)
        shared_space_discounts = data.get("shared_space_discounts") or {}
        shared_space_usable_space = data.get("shared_space_usable_space") or {}
        shared_space_discount_reasons = data.get("shared_space_discount_reasons") or {}
        if not isinstance(shared_space_discounts, dict):
            raise ValueError("shared_space_discounts must be an object keyed by sale-item ID.")
        if not isinstance(shared_space_usable_space, dict):
            raise ValueError("shared_space_usable_space must be an object keyed by sale-item ID.")
        if not isinstance(shared_space_discount_reasons, dict):
            raise ValueError("shared_space_discount_reasons must be an object keyed by sale-item ID.")
        batch = create_batch(
            str(data.get("name") or "").strip(),
            notes=str(data.get("notes") or "").strip() or None,
            transport_mode=str(data.get("transport_mode") or ShipmentBatch.MODE_SEA).strip().lower(),
            sale_ids=data.get("sale_ids") or [],
            purchase_ids=data.get("purchase_ids") or [],
            packing_order_ids=data.get("packing_order_ids") or [],
            shared_space_discounts=shared_space_discounts,
            shared_space_usable_space=shared_space_usable_space,
            shared_space_discount_reasons=shared_space_discount_reasons,
            user=g.api_user,
            commit=False,
        )
        return _mobile_finish(op, "create_batch", 201, _batch_json(batch))
    except (TypeError, ValueError, BatchValidationError) as e:
        db.session.rollback()
        return jsonify({"error": str(e)}), 400


@api_bp.route("/v1/batches/<int:batch_id>/sales/<int:sale_id>", methods=("POST",))
@require_api_token
def mobile_batch_sale(batch_id, sale_id):
    data = request.get_json(silent=True) or {}
    try:
        op, existing = _mobile_operation(data)
        if existing:
            return _mobile_replay(existing)
        batch = ShipmentBatch.query.get_or_404(batch_id)
        Sale.query.get_or_404(sale_id)
        raise BatchValidationError(
            "Shipment contents are locked when the batch is created. Sales must be selected at creation."
        )
    except (ValueError, BatchValidationError) as e:
        db.session.rollback()
        return jsonify({"error": str(e)}), 400


@api_bp.route("/v1/batches/<int:batch_id>/sales/bulk", methods=("POST",))
@require_api_token
def mobile_batch_sales_bulk(batch_id):
    data = request.get_json(silent=True) or {}
    try:
        op, existing = _mobile_operation(data)
        if existing:
            return _mobile_replay(existing)

        add_ids = [int(x) for x in (data.get("add_sale_ids") or [])]
        remove_ids = [int(x) for x in (data.get("remove_sale_ids") or [])]
        if not add_ids and not remove_ids:
            raise ValueError("Select at least one sale to add or remove.")

        batch = update_batch_sales(
            batch_id,
            add_sale_ids=add_ids,
            remove_sale_ids=remove_ids,
            commit=False,
        )
        return _mobile_finish(
            op,
            "batch_sales_bulk",
            200,
            _batch_json(batch),
        )
    except (TypeError, ValueError, BatchValidationError) as e:
        db.session.rollback()
        return jsonify({"error": str(e)}), 400


@api_bp.route("/v1/batches/<int:batch_id>/arrive", methods=("POST",))
@require_api_token
@require_admin_api
def mobile_batch_arrive(batch_id):
    data = request.get_json(silent=True) or {}
    try:
        op, existing = _mobile_operation(data)
        if existing:
            return _mobile_replay(existing)

        # Keep arrival calculations, audit/notification rows and the
        # idempotency response in one transaction for safe retry/replay.
        batch = mark_arrived(batch_id, commit=False)
        return _mobile_finish(op, "batch_arrive", 200, _batch_json(batch))
    except (ValueError, BatchValidationError) as e:
        db.session.rollback()
        return jsonify({"error": str(e)}), 400
    except RateMissingError as e:
        db.session.rollback()
        return jsonify({"error": str(e)}), 400
    except Exception:
        db.session.rollback()
        raise


@api_bp.route("/v1/batches/<int:batch_id>/undo-arrival", methods=("POST",))
@require_api_token
@require_admin_api
def mobile_batch_undo_arrival(batch_id):
    data = request.get_json(silent=True) or {}
    try:
        op, existing = _mobile_operation(data)
        if existing:
            return _mobile_replay(existing)
        # Commit the reversal and idempotency response atomically.
        batch = mark_unarrived(batch_id, user_id=g.api_user.id, commit=False)
        payload = _batch_json(batch)
        return _mobile_finish(op, "batch_undo_arrival", 200, payload)
    except (ValueError, BatchValidationError) as e:
        db.session.rollback()
        return jsonify({"error": str(e)}), 400


@api_bp.route("/v1/deliveries", methods=("GET",))
@require_api_token
def mobile_deliveries():
    rows = (
        Delivery.query
        .options(selectinload(Delivery.sales), selectinload(Delivery.status_events).joinedload(DeliveryStatusEvent.changed_by))
        .order_by(Delivery.id.desc())
        .all()
    )
    return jsonify([_delivery_json(x) for x in rows])


@api_bp.route("/v1/deliveries/ready", methods=("GET",))
@require_api_token
def mobile_ready_deliveries():
    from sqlalchemy import or_
    rows = (
        Sale.query.options(
            selectinload(Sale.items).joinedload(SaleItem.product),
            selectinload(Sale.payments).joinedload(SalePayment.verified_by),
            selectinload(Sale.payments).joinedload(SalePayment.voided_by),
            selectinload(Sale.journey_events),
            joinedload(Sale.batch),
            joinedload(Sale.delivery),
        )
        .filter(or_(Sale.shipping_payment_settled.is_(True), Sale.sale_type == "stock"),
                Sale.delivery_id.is_(None), Sale.order_status != "Cancelled")
        .order_by(Sale.id.desc()).all()
    )
    return jsonify([_sale_json(x) for x in rows])


@api_bp.route("/v1/deliveries/suggestions", methods=("GET",))
@require_api_token
def mobile_delivery_suggestions():
    """Optional joint-delivery suggestions across all ready preorder and stock sales,
    regardless of inbound shipment batch. The handler chooses which sales to combine."""
    return jsonify(find_consolidation_groups())


def _group_sales_into_delivery_parcels(sales):
    """Keep each recipient's orders together while a run can carry many recipients."""
    groups = {}
    for sale in sales:
        raw_digits = "".join(ch for ch in str(sale.customer_phone or "") if ch.isdigit())
        digits = raw_digits[-10:] if len(raw_digits) >= 10 else ""
        name = str(sale.customer_name or "").strip().lower()
        address = str(sale.customer_address or "").strip().lower()
        key = ("phone", digits) if digits else ("identity", (name, address)) if (name and address) else ("sale", sale.id)
        groups.setdefault(key, []).append(sale)
    return list(groups.values())


@api_bp.route("/v1/deliveries", methods=("POST",))
@require_api_token
def mobile_create_delivery():
    data = request.get_json(silent=True)
    if not isinstance(data, dict):
        return jsonify({"error": "A JSON object is required."}), 400
    try:
        op, existing = _mobile_operation(data)
        if existing: return _mobile_replay(existing)
        raw_ids = data.get("sale_ids")
        if not isinstance(raw_ids, list) or not raw_ids:
            raise ValueError("Select at least one sale using a list of sale IDs.")
        if len(raw_ids) > 100:
            raise ValueError("A single delivery can contain no more than 100 sales.")
        if any(
            isinstance(value, bool)
            or not (
                isinstance(value, int)
                or (isinstance(value, str) and value.isdigit())
            )
            for value in raw_ids
        ):
            raise ValueError("Every sale ID must be a positive integer.")
        ids = [int(value) for value in raw_ids]
        if any(value <= 0 for value in ids):
            raise ValueError("Every sale ID must be a positive integer.")
        if len(set(ids)) != len(ids):
            raise ValueError("A sale can only be included once in a delivery.")
        sales = Sale.query.filter(Sale.id.in_(ids)).all()
        if len(sales) != len(ids): raise ValueError("One or more sales were not found.")
        for s in sales:
            if s.delivery_id is not None: raise ValueError(f"Sale #{s.id} is already assigned to a delivery.")
            if not s.ready_for_delivery: raise ValueError(f"Sale #{s.id} is not ready for delivery.")
        consolidation_type = check_consolidation(sales)
        method=str(data.get("method") or "").strip()
        if not method: raise ValueError("Delivery method is required.")
        d=Delivery(
            method=method,
            status=Delivery.STATUS_PENDING,
            is_consolidated=len(sales)>1,
            consolidation_type=consolidation_type,
            delivery_address=str(data.get("delivery_address") or "").strip() or sales[0].customer_address,
            notes=str(data.get("notes") or "").strip() or None,
            courier_name=str(data.get("courier_name") or "").strip() or None,
            courier_phone=str(data.get("courier_phone") or "").strip() or None,
        )
        db.session.add(d)
        db.session.flush()
        db.session.add(DeliveryStatusEvent(
            delivery_id=d.id, from_status=None,
            to_status=Delivery.STATUS_PENDING, note="Delivery created",
            changed_by_user_id=g.api_user.id,
        ))
        for group in _group_sales_into_delivery_parcels(sales):
            first = group[0]
            parcel = DeliveryParcel(delivery_id=d.id, customer_name=first.customer_name, customer_phone=first.customer_phone,
                customer_sale_phone_snapshot=first.customer_phone, delivery_address=first.customer_address or d.delivery_address,
                status=DeliveryParcel.STATUS_PENDING)
            parcel.sales.extend(group)
            db.session.add(parcel); db.session.flush()
            db.session.add(DeliveryParcelStatusEvent(parcel_id=parcel.id, from_status=None, to_status=DeliveryParcel.STATUS_PENDING,
                note="Parcel created", changed_by_user_id=g.api_user.id))
            for sale in group: sale.delivery_id=d.id
        record_audit(
            "delivery.create",
            target_type="delivery",
            target_id=d.id,
            details={"sale_ids": [s.id for s in sales], "method": method, "source": "api"},
            user=g.api_user,
        )
        return _mobile_finish(op,"create_delivery",201,_delivery_json(d))
    except (TypeError, ValueError) as e:
        db.session.rollback(); return jsonify({"error":str(e)}),400


def _validate_return_start(delivery, now=None):
    """Allow a return to begin only within seven days of confirmed delivery."""
    if delivery.status != Delivery.STATUS_DELIVERED:
        raise ValueError("A return can only begin after the parcel has been marked delivered.")
    if not delivery.delivered_at:
        raise ValueError("The delivery date is missing; return eligibility cannot be verified.")
    now = now or datetime.utcnow()
    if now > delivery.delivered_at + timedelta(days=7):
        raise ValueError("The 7-day return window has expired. Returns are no longer available for this delivery.")


def _validate_delivery_completion(status, recipient_name, proof_reference):
    """Require auditable proof at the API boundary before confirming delivery."""
    if status == Delivery.STATUS_DELIVERED:
        if not str(recipient_name or "").strip():
            raise ValueError("Recipient name is required to confirm delivery.")
        if not str(proof_reference or "").strip():
            raise ValueError("Proof of delivery reference is required to confirm delivery.")


def _validate_delivery_dispatch(delivery):
    """Do not allow dispatch until the parcel and customer hand-off are documented."""
    if not delivery.package_weight_kg or delivery.package_weight_kg <= 0:
        raise ValueError("Enter the parcel's actual packed weight before dispatch.")
    if not str(delivery.package_dimensions or "").strip():
        raise ValueError("Enter the parcel dimensions before dispatch.")
    if not delivery.opened_photo_data or not delivery.sealed_photo_data or not delivery.collage_photo_data:
        raise ValueError("Upload both the opened and sealed parcel photographs before dispatch.")
    if not delivery.customer_contact_phone or not delivery.customer_phone_confirmed:
        raise ValueError("The handler must confirm the customer's delivery phone number before dispatch.")
    if delivery.sales:
        latest_sale_phone = "".join(ch for ch in str(delivery.sales[0].customer_phone or "") if ch.isdigit())[-10:]
        saved_sale_phone = "".join(ch for ch in str(delivery.customer_sale_phone_snapshot or "") if ch.isdigit())[-10:]
        if latest_sale_phone and latest_sale_phone != saved_sale_phone:
            raise ValueError("The sale's contact number has changed. Confirm the updated sale number again before dispatch.")
    if not delivery.expected_delivery_at and not delivery.route_duration_minutes:
        raise ValueError("Enter an estimated delivery time before dispatch.")
    if delivery.delivery_type not in {"interstate_transport", "intra_city_public_transport", "courier"}:
        raise ValueError("Choose a delivery method before dispatch.")
    if delivery.delivery_type == "interstate_transport" and delivery.route_type != "interstate":
        raise ValueError("Interstate transport requires an interstate destination.")
    if delivery.delivery_type == "intra_city_public_transport" and delivery.route_type != "intra_city":
        raise ValueError("Public transport is only for another location within the handler's city.")
    if delivery.delivery_type == "courier":
        if not delivery.logistics_company_id or not delivery.logistics_company or not delivery.logistics_company.is_active:
            raise ValueError("Select an active logistics company before courier dispatch.")
        if not str(delivery.courier_tracking_number or "").strip():
            raise ValueError("Enter the courier tracking number before dispatch.")
        if delivery.courier_estimated_charge is None or delivery.courier_chargeable_weight_kg is None:
            raise ValueError("Calculate and save the courier's weight/dimension charge before dispatch.")


@api_bp.route("/v1/deliveries/<int:delivery_id>/status", methods=("POST",))
@require_api_token
def mobile_delivery_status(delivery_id):
    data = request.get_json(silent=True) or {}
    try:
        op, existing = _mobile_operation(data)
        if existing:
            return _mobile_replay(existing)
        d = Delivery.query.options(
            selectinload(Delivery.sales),
            selectinload(Delivery.status_events).joinedload(DeliveryStatusEvent.changed_by),
        ).get_or_404(delivery_id)
        if d.parcels:
            raise ValueError("This is a delivery run. Update each customer parcel independently.")
        status = str(data.get("status") or "").strip()
        if status not in {
            Delivery.STATUS_PENDING, Delivery.STATUS_OUT_FOR_DELIVERY,
            Delivery.STATUS_DELIVERED, Delivery.STATUS_RETURN_IN_PROGRESS,
            Delivery.STATUS_RETURNED,
        }:
            raise ValueError("Invalid delivery status.")

        old_status = d.status
        if status == Delivery.STATUS_OUT_FOR_DELIVERY and old_status != Delivery.STATUS_PENDING:
            raise ValueError("Only a pending parcel can be dispatched.")
        if status == Delivery.STATUS_DELIVERED and old_status != Delivery.STATUS_OUT_FOR_DELIVERY:
            raise ValueError("A parcel must be out for delivery before it can be marked delivered.")
        if status == Delivery.STATUS_RETURN_IN_PROGRESS:
            _validate_return_start(d)
        if status == Delivery.STATUS_RETURNED and old_status != Delivery.STATUS_RETURN_IN_PROGRESS:
            raise ValueError("A parcel must be marked Return in Progress before confirming it has been returned.")
        for field in ("courier_name", "courier_phone", "recipient_name", "proof_reference", "failure_reason"):
            if field in data:
                value = str(data.get(field) or "").strip()
                setattr(d, field, value or None)

        note = str(data.get("history_note") or "").strip() or None
        if status == Delivery.STATUS_OUT_FOR_DELIVERY:
            _validate_delivery_dispatch(d)
        _validate_delivery_completion(status, d.recipient_name, d.proof_reference)
        now = datetime.utcnow()
        if status == Delivery.STATUS_OUT_FOR_DELIVERY and d.route_duration_minutes:
            d.expected_delivery_at = now + timedelta(minutes=d.route_duration_minutes)
        d.status = status
        if status == Delivery.STATUS_OUT_FOR_DELIVERY:
            if not d.shipped_at:
                d.shipped_at = now
            for sale in d.sales:
                sale.order_status = "Shipped"
        if status == Delivery.STATUS_DELIVERED:
            d.delivered_at = now
            for sale in d.sales:
                sale.order_status = "Delivered"
        elif status == Delivery.STATUS_RETURNED:
            d.returned_at = now
            for sale in d.sales:
                sale.order_status = "Returned"

        if old_status != status:
            db.session.add(DeliveryStatusEvent(
                delivery_id=d.id,
                from_status=old_status,
                to_status=status,
                note=note or d.failure_reason,
                changed_by_user_id=g.api_user.id,
                created_at=now,
            ))

        record_audit(
            "delivery.status",
            target_type="delivery",
            target_id=d.id,
            details={
                "from": old_status, "to": status,
                "sale_ids": [s.id for s in d.sales], "source": "api",
                "courier_name": d.courier_name,
                "recipient_name": d.recipient_name,
            },
            user=g.api_user,
        )
        return _mobile_finish(op, "delivery_status", 200, _delivery_json(d))
    except ValueError as e:
        db.session.rollback()
        return jsonify({"error": str(e)}), 400


@api_bp.route("/v1/deliveries/<int:delivery_id>/label", methods=("POST",))
@require_api_token
def mobile_prepare_label(delivery_id):
    data=request.get_json(silent=True) or {}
    try:
        op,existing=_mobile_operation(data)
        if existing:return _mobile_replay(existing)
        d=Delivery.query.options(selectinload(Delivery.sales), selectinload(Delivery.status_events).joinedload(DeliveryStatusEvent.changed_by)).get_or_404(delivery_id)
        if d.parcels:
            return jsonify({"error": "This run contains individual customer parcels. Save package details on each parcel."}), 409
        if d.status != Delivery.STATUS_PENDING:
            return jsonify({"error": "Parcel dimensions are locked after dispatch."}), 409
        weight = _validated_api_decimal(
            data.get("package_weight_kg"), "Package weight",
            minimum=Decimal("0.001"), maximum=Decimal("9999999.999"), decimal_places=3,
        )
        dims = str(data.get("package_dimensions") or "").strip()
        if not dims or len(dims) > 100:
            raise ValueError("Package dimensions are required and must be 100 characters or fewer.")
        d.package_weight_kg = weight
        d.package_dimensions = dims
        d.remarks = str(data.get("remarks") or "").strip() or None
        for field in ("package_length_cm", "package_width_cm", "package_height_cm"):
            if data.get(field) not in (None, ""):
                parsed = _validated_api_decimal(
                    data[field], field.replace("_", " ").title(),
                    minimum=Decimal("0.01"), maximum=Decimal("99999999.99"), decimal_places=2,
                )
                setattr(d, field, parsed)
        record_audit("delivery.label_update", target_type="delivery", target_id=d.id,
                     details={"source": "api"}, user=g.api_user)
        return _mobile_finish(op,"prepare_label",200,_delivery_json(d))
    except (ValueError,InvalidOperation) as e:
        db.session.rollback();return jsonify({"error":str(e)}),400


@api_bp.route("/v1/deliveries/<int:delivery_id>/label.pdf", methods=("GET",))
@require_api_token
def mobile_label_pdf(delivery_id):
    from app.services.labels import label_ready, generate_label_pdf
    delivery = Delivery.query.options(selectinload(Delivery.sales)).get_or_404(delivery_id)
    if delivery.parcels:
        return jsonify({"error": "This run contains individual customer parcels. Generate a label from each parcel card."}), 409
    if not label_ready(delivery):
        return jsonify({"error": "Enter package weight and dimensions before generating the label."}), 400
    pdf = generate_label_pdf(delivery)
    name = delivery.sales[0].order_id if delivery.sales else str(delivery.id)
    from flask import send_file
    return send_file(pdf, mimetype="application/pdf", as_attachment=True, download_name=f"label-{name}.pdf")




# ---------------------------------------------------------------------------
# MILESTONE 4 — LOGISTICS DIRECTORY, PARCEL EVIDENCE AND DISPATCH NOTICES
# ---------------------------------------------------------------------------
def _logistics_company_json(company):
    return {
        "id": company.id,
        "name": company.name,
        "contact_phone": company.contact_phone,
        "website": company.website,
        "tracking_url_template": company.tracking_url_template,
        "is_active": bool(company.is_active),
        "rates": [{
            "id": rate.id,
            "route_type": rate.route_type,
            "min_weight_kg": float(rate.min_weight_kg or 0),
            "max_weight_kg": float(rate.max_weight_kg) if rate.max_weight_kg is not None else None,
            "base_fee": float(rate.base_fee or 0),
            "price_per_kg": float(rate.price_per_kg or 0),
            "volumetric_divisor": float(rate.volumetric_divisor or 5000),
        } for rate in company.rates],
    }


def _delivery_image(raw_value, mimetype):
    from PIL import Image, ImageOps
    if mimetype not in {"image/jpeg", "image/png", "image/webp"}:
        raise ValueError("Use a JPEG, PNG or WebP parcel photograph.")
    try:
        raw = base64.b64decode(str(raw_value or ""), validate=True)
    except Exception:
        raise ValueError("The parcel photograph is not valid base64 data.")
    if not raw or len(raw) > 5 * 1024 * 1024:
        raise ValueError("Each parcel photograph must be between 1 byte and 5 MB.")
    try:
        with Image.open(io.BytesIO(raw)) as source:
            source.verify()
        with Image.open(io.BytesIO(raw)) as source:
            image = ImageOps.exif_transpose(source).convert("RGB")
            if image.width > 7000 or image.height > 7000:
                raise ValueError("Parcel photograph dimensions are too large.")
            image.thumbnail((2400, 2400), Image.Resampling.LANCZOS)
            output = io.BytesIO()
            image.save(output, format="JPEG", quality=88, optimize=True)
            return output.getvalue(), "image/jpeg", image.copy()
    except ValueError:
        raise
    except Exception:
        raise ValueError("The uploaded file is not a readable image.")


def _build_delivery_collage(opened, sealed):
    from PIL import Image, ImageDraw, ImageFont, ImageOps
    from pathlib import Path

    # Two edge-to-edge photo panels: no wide white gutter or letterboxed photos.
    tile_w, tile_h, header_h = 900, 720, 104
    canvas = Image.new("RGB", (tile_w * 2, tile_h + header_h), "#ffffff")
    draw = ImageDraw.Draw(canvas)
    try:
        caption_font = ImageFont.truetype("DejaVuSans-Bold.ttf", 30)
    except OSError:
        caption_font = ImageFont.load_default()

    captions = (
        "OPENED PARCEL & CONTENTS VERIFIED",
        "SEALED PARCEL READY FOR DISPATCH",
    )
    for index, (source, caption) in enumerate(zip((opened, sealed), captions)):
        x = index * tile_w
        draw.rectangle((x, 0, x + tile_w - 1, header_h - 1), fill="#07543d")
        bounds = draw.textbbox((0, 0), caption, font=caption_font)
        text_w = bounds[2] - bounds[0]
        text_h = bounds[3] - bounds[1]
        draw.text(
            (x + (tile_w - text_w) // 2, (header_h - text_h) // 2 - bounds[1]),
            caption,
            font=caption_font,
            fill="#ffffff",
            stroke_width=1,
            stroke_fill="#043b2b",
        )
        panel = ImageOps.fit(
            source.convert("RGB"),
            (tile_w, tile_h),
            method=Image.Resampling.LANCZOS,
            centering=(0.5, 0.5),
        )
        canvas.paste(panel, (x, header_h))

    # Use the repository's actual OmaBuy cart logo once, as one watermark
    # spanning the centre seam of the combined two-photo collage.
    logo_path = Path(__file__).resolve().parent / "static" / "logo.png"
    if logo_path.is_file():
        with Image.open(logo_path) as logo_source:
            logo = logo_source.convert("RGBA")
        logo.thumbnail((680, 190), Image.Resampling.LANCZOS)
        logo.putalpha(logo.getchannel("A").point(lambda value: int(value * 0.34)))
        x = (canvas.width - logo.width) // 2
        y = header_h + (tile_h - logo.height) // 2
        canvas_rgba = canvas.convert("RGBA")
        canvas_rgba.alpha_composite(logo, (x, y))
        canvas = canvas_rgba.convert("RGB")

    output = io.BytesIO()
    canvas.save(output, format="JPEG", quality=90, optimize=True)
    return output.getvalue()


def _delivery_notification_message(delivery):
    customer = delivery.sales[0].customer_name if delivery.sales else "Customer"
    order_numbers = [
        str(sale.order_id).strip()
        for sale in delivery.sales
        if getattr(sale, "order_id", None)
    ]
    sales_number = ", ".join(dict.fromkeys(order_numbers)) or "N/A"
    company = delivery.logistics_company
    delivery_method = company.name if company else "Public transport"

    lines = [
        f"Hello {customer}, your parcel is on its way.",
        f"Sales number: {sales_number}.",
        f"Delivery method: {delivery_method}.",
    ]
    if company:
        if delivery.courier_tracking_number:
            lines.append(f"Tracking number: {delivery.courier_tracking_number}.")
    elif delivery.courier_phone:
        lines.append(f"Courier phone: {delivery.courier_phone}.")

    if company:
        lines.append("Estimated delivery: 1–5 days from now.")
    elif delivery.expected_delivery_at:
        expected_local = delivery.expected_delivery_at.replace(tzinfo=ZoneInfo("UTC")).astimezone(ZoneInfo("Africa/Lagos"))
        lines.append("Estimated delivery: " + expected_local.strftime("%d %b %Y, %I:%M %p") + ".")
    elif delivery.route_duration_minutes:
        lines.append(f"Estimated delivery: about {delivery.route_duration_minutes} minutes; please allow for traffic and handover delays.")
    else:
        lines.append("Estimated delivery: Please contact the courier for an update.")

    lines.append("Please keep your phone available for the courier.")
    return "\n".join(lines)

@api_bp.route("/v1/logistics-companies", methods=("GET",))
@require_api_token
def mobile_logistics_companies():
    rows = LogisticsCompany.query.order_by(LogisticsCompany.is_active.desc(), LogisticsCompany.name).all()
    return jsonify([_logistics_company_json(row) for row in rows])


@api_bp.route("/v1/logistics-companies", methods=("POST",))
@require_api_token
@require_admin_api
def mobile_create_logistics_company():
    data = request.get_json(silent=True) or {}
    name = str(data.get("name") or "").strip()
    if not name:
        return jsonify({"error": "Logistics company name is required."}), 400
    if LogisticsCompany.query.filter(db.func.lower(LogisticsCompany.name) == name.lower()).first():
        return jsonify({"error": "A logistics company with this name already exists."}), 409
    company = LogisticsCompany(
        name=name[:160],
        contact_phone=str(data.get("contact_phone") or "").strip() or None,
        website=str(data.get("website") or "").strip() or None,
        tracking_url_template=str(data.get("tracking_url_template") or "").strip() or None,
        is_active=bool(data.get("is_active", True)),
    )
    db.session.add(company)
    db.session.flush()
    record_audit("logistics_company.create", target_type="logistics_company",
                 target_id=company.id, details={"name": company.name}, user=g.api_user)
    db.session.commit()
    return jsonify(_logistics_company_json(company)), 201


@api_bp.route("/v1/logistics-companies/<int:company_id>", methods=("PUT",))
@require_api_token
@require_admin_api
def mobile_update_logistics_company(company_id):
    company = LogisticsCompany.query.get_or_404(company_id)
    data = request.get_json(silent=True) or {}
    if "name" in data:
        name = str(data.get("name") or "").strip()
        if not name:
            return jsonify({"error": "Company name cannot be empty."}), 400
        duplicate = LogisticsCompany.query.filter(
            db.func.lower(LogisticsCompany.name) == name.lower(),
            LogisticsCompany.id != company.id,
        ).first()
        if duplicate:
            return jsonify({"error": "Another logistics company already uses this name."}), 409
        company.name = name[:160]
    for field in ("contact_phone", "website", "tracking_url_template"):
        if field in data:
            setattr(company, field, str(data.get(field) or "").strip() or None)
    if "is_active" in data:
        company.is_active = bool(data["is_active"])
    record_audit("logistics_company.update", target_type="logistics_company",
                 target_id=company.id, details={"name": company.name}, user=g.api_user)
    db.session.commit()
    return jsonify(_logistics_company_json(company))


@api_bp.route("/v1/logistics-companies/<int:company_id>/rates", methods=("POST",))
@require_api_token
@require_admin_api
def mobile_add_logistics_rate(company_id):
    company = LogisticsCompany.query.get_or_404(company_id)
    data = request.get_json(silent=True) or {}
    try:
        route = str(data.get("route_type") or "both").strip()
        if route not in {"interstate", "intra_city", "both"}:
            raise ValueError("Choose interstate, intra-city or both routes.")
        minimum = _validated_api_decimal(
            data.get("min_weight_kg", 0), "Minimum weight",
            minimum=Decimal("0"), maximum=Decimal("9999999.999"), decimal_places=3,
        )
        maximum = (
            _validated_api_decimal(
                data["max_weight_kg"], "Maximum weight",
                minimum=Decimal("0.001"), maximum=Decimal("9999999.999"), decimal_places=3,
            )
            if data.get("max_weight_kg") not in (None, "") else None
        )
        base = _validated_api_decimal(
            data.get("base_fee", 0), "Base fee",
            minimum=Decimal("0"), maximum=Decimal("9999999999.99"), decimal_places=2,
        )
        per_kg = _validated_api_decimal(
            data.get("price_per_kg", 0), "Price per kg",
            minimum=Decimal("0"), maximum=Decimal("9999999999.99"), decimal_places=2,
        )
        divisor = _validated_api_decimal(
            data.get("volumetric_divisor", 5000), "Volumetric divisor",
            minimum=Decimal("0.01"), maximum=Decimal("99999999.99"), decimal_places=2,
        )
        if maximum is not None and maximum <= minimum:
            raise ValueError("Maximum weight must be greater than minimum weight.")
        rate = LogisticsCompanyRate(
            company_id=company.id, route_type=route, min_weight_kg=minimum,
            max_weight_kg=maximum, base_fee=base, price_per_kg=per_kg,
            volumetric_divisor=divisor,
        )
        db.session.add(rate)
        record_audit("logistics_rate.create", target_type="logistics_company",
                     target_id=company.id, details={"route_type": route}, user=g.api_user)
        db.session.commit()
        return jsonify(_logistics_company_json(company)), 201
    except (ValueError, InvalidOperation) as exc:
        db.session.rollback()
        return jsonify({"error": str(exc)}), 400


@api_bp.route("/v1/logistics-company-rates/<int:rate_id>", methods=("DELETE",))
@require_api_token
@require_admin_api
def mobile_delete_logistics_rate(rate_id):
    rate = LogisticsCompanyRate.query.get_or_404(rate_id)
    company_id = rate.company_id
    db.session.delete(rate)
    record_audit("logistics_rate.delete", target_type="logistics_company",
                 target_id=company_id, details={"rate_id": rate_id}, user=g.api_user)
    db.session.commit()
    return jsonify({"deleted": True, "rate_id": rate_id})


@api_bp.route("/v1/logistics-companies/<int:company_id>/quote", methods=("POST",))
@require_api_token
def mobile_logistics_quote(company_id):
    company = LogisticsCompany.query.filter_by(id=company_id, is_active=True).first_or_404()
    data = request.get_json(silent=True) or {}
    try:
        route = str(data.get("route_type") or "").strip()
        weight = _validated_api_decimal(
            data.get("weight_kg") or "0", "Actual weight",
            minimum=Decimal("0.001"), maximum=Decimal("9999999.999"), decimal_places=3,
        )
        length = _validated_api_decimal(
            data.get("length_cm") or "0", "Length",
            minimum=Decimal("0.01"), maximum=Decimal("99999999.99"), decimal_places=2,
        )
        width = _validated_api_decimal(
            data.get("width_cm") or "0", "Width",
            minimum=Decimal("0.01"), maximum=Decimal("99999999.99"), decimal_places=2,
        )
        height = _validated_api_decimal(
            data.get("height_cm") or "0", "Height",
            minimum=Decimal("0.01"), maximum=Decimal("99999999.99"), decimal_places=2,
        )
        if route not in {"interstate", "intra_city"}:
            raise ValueError("Choose interstate or intra-city delivery.")
        matching = []
        for candidate in company.rates:
            if candidate.route_type not in {route, "both"}:
                continue
            divisor = Decimal(candidate.volumetric_divisor or 0)
            if not divisor.is_finite() or divisor <= 0:
                continue
            candidate_volumetric = (length * width * height) / divisor
            candidate_chargeable = max(weight, candidate_volumetric)
            if not candidate_chargeable.is_finite() or candidate_chargeable > Decimal("9999999.999"):
                raise ValueError("Courier chargeable weight exceeds the supported parcel limit.")
            if candidate_chargeable < Decimal(candidate.min_weight_kg or 0):
                continue
            if candidate.max_weight_kg is not None and candidate_chargeable > Decimal(candidate.max_weight_kg):
                continue
            matching.append((candidate, candidate_volumetric, candidate_chargeable))
        if not matching:
            raise ValueError("No rate card covers this route and chargeable (actual or volumetric) weight.")
        rate, volumetric, chargeable = sorted(
            matching, key=lambda item: Decimal(item[0].min_weight_kg or 0), reverse=True
        )[0]
        total = Decimal(rate.base_fee or 0) + chargeable * Decimal(rate.price_per_kg or 0)
        if not total.is_finite() or total > Decimal("9999999999.99"):
            raise ValueError("Courier quote exceeds the supported charge amount.")
        return jsonify({
            "company_id": company.id, "company_name": company.name, "route_type": route,
            "actual_weight_kg": float(weight), "volumetric_weight_kg": float(volumetric),
            "chargeable_weight_kg": float(chargeable), "base_fee": float(rate.base_fee or 0),
            "price_per_kg": float(rate.price_per_kg or 0), "estimated_charge": float(total),
            "currency": "NGN", "rate_id": rate.id,
        })
    except (ValueError, InvalidOperation) as exc:
        return jsonify({"error": str(exc)}), 400


@api_bp.route("/v1/deliveries/<int:delivery_id>/preparation", methods=("POST",))
@require_api_token
def mobile_delivery_preparation(delivery_id):
    data = request.get_json(silent=True) or {}
    delivery = Delivery.query.options(selectinload(Delivery.sales)).get_or_404(delivery_id)
    if delivery.status != Delivery.STATUS_PENDING:
        return jsonify({"error": "Dispatch preparation is locked after the parcel leaves Pending status."}), 409
    if delivery.parcels:
        return jsonify({"error": "This delivery is a parcel run. Prepare each customer parcel separately."}), 409
    try:
        delivery_type = str(data.get("delivery_type") or "").strip()
        route_type = str(data.get("route_type") or "").strip()
        if delivery_type not in {"interstate_transport", "intra_city_public_transport", "courier"}:
            raise ValueError("Choose interstate transport, intra-city public transport or courier.")
        if route_type not in {"interstate", "intra_city"}:
            raise ValueError("Choose whether the destination is interstate or within the handler's city.")
        if delivery_type == "interstate_transport" and route_type != "interstate":
            raise ValueError("Interstate transport must be used for an interstate destination.")
        if delivery_type == "intra_city_public_transport" and route_type != "intra_city":
            raise ValueError("Public transport is for another location within the handler's city.")
        if delivery_type == "courier":
            company_id = int(data.get("logistics_company_id") or 0)
            company = LogisticsCompany.query.filter_by(id=company_id, is_active=True).first()
            if not company:
                raise ValueError("Select an active logistics company for courier delivery.")
            delivery.logistics_company_id = company.id
            delivery.courier_name = company.name
            delivery.courier_phone = company.contact_phone
            tracking = str(data.get("courier_tracking_number") or "").strip()
            if not tracking:
                raise ValueError("Courier tracking number is required.")
            delivery.courier_tracking_number = tracking[:160]
            actual_weight = Decimal(str(delivery.package_weight_kg or "0"))
            length_cm = Decimal(str(delivery.package_length_cm or "0"))
            width_cm = Decimal(str(delivery.package_width_cm or "0"))
            height_cm = Decimal(str(delivery.package_height_cm or "0"))
            if actual_weight <= 0 or min(length_cm, width_cm, height_cm) <= 0:
                raise ValueError("Save the actual parcel weight and all three dimensions before choosing a courier.")
            quotes = []
            for tariff in company.rates:
                if tariff.route_type not in {route_type, "both"}:
                    continue
                volumetric = (length_cm * width_cm * height_cm) / Decimal(tariff.volumetric_divisor)
                chargeable = max(actual_weight, volumetric)
                if not chargeable.is_finite() or chargeable > Decimal("9999999.999"):
                    raise ValueError("Courier chargeable weight exceeds the supported parcel limit.")
                if chargeable < Decimal(tariff.min_weight_kg or 0):
                    continue
                if tariff.max_weight_kg is not None and chargeable > Decimal(tariff.max_weight_kg):
                    continue
                quotes.append((tariff, chargeable))
            if not quotes:
                raise ValueError("This logistics company has no configured rate for this route and parcel's chargeable weight.")
            tariff, chargeable = sorted(quotes, key=lambda item: Decimal(item[0].min_weight_kg or 0), reverse=True)[0]
            estimated_charge = (
                Decimal(tariff.base_fee or 0) + chargeable * Decimal(tariff.price_per_kg or 0)
            ).quantize(Decimal("0.01"))
            if estimated_charge > Decimal("9999999999.99"):
                raise ValueError("Courier quote exceeds the supported charge amount.")
            delivery.courier_chargeable_weight_kg = chargeable.quantize(Decimal("0.001"))
            delivery.courier_estimated_charge = estimated_charge
        else:
            delivery.logistics_company_id = None
            delivery.courier_name = None
            delivery.courier_phone = None
            delivery.courier_tracking_number = None
            delivery.courier_estimated_charge = None
            delivery.courier_chargeable_weight_kg = None
        phone = str(data.get("customer_contact_phone") or "").strip()
        current_sale_phone = str(delivery.sales[0].customer_phone or "").strip() if delivery.sales else ""
        observed_sale_phone = str(data.get("sale_phone_at_confirmation") or "").strip()
        current_digits = "".join(ch for ch in current_sale_phone if ch.isdigit())[-10:]
        observed_digits = "".join(ch for ch in observed_sale_phone if ch.isdigit())[-10:]
        if current_digits and current_digits != observed_digits:
            raise ValueError("The sale's phone number changed while this parcel was being prepared. Refresh and confirm the latest number.")
        if not phone:
            phone = current_sale_phone
        if not phone:
            raise ValueError("A customer delivery phone number is required.")
        confirmed = bool(data.get("customer_phone_confirmed"))
        if confirmed and not bool(
            delivery.customer_phone_confirmed
            and delivery.customer_contact_phone == phone
            and delivery.customer_sale_phone_snapshot == current_sale_phone
        ):
            delivery.customer_phone_confirmed_at = datetime.utcnow()
        if not confirmed:
            delivery.customer_phone_confirmed_at = None
        delivery.customer_contact_phone = phone[:50]
        delivery.customer_sale_phone_snapshot = current_sale_phone[:50] or None
        delivery.customer_phone_confirmed = confirmed
        delivery.delivery_type = delivery_type
        delivery.route_type = route_type
        delivery.method = (
            f"Courier — {delivery.logistics_company.name}"
            if delivery_type == "courier" and delivery.logistics_company
            else {
                "interstate_transport": "Interstate transport",
                "intra_city_public_transport": "Intra-city public transport",
                "courier": "Courier",
            }[delivery_type]
        )
        delivery.handler_origin = str(data.get("handler_origin") or "").strip() or None
        if "delivery_address" in data:
            delivery.delivery_address = str(data.get("delivery_address") or "").strip() or None
        delivery.route_distance_km = (
            _validated_api_decimal(
                data["route_distance_km"], "Route distance",
                minimum=Decimal("0.01"), maximum=Decimal("99999999.99"), decimal_places=2,
            ) if data.get("route_distance_km") not in (None, "") else None
        )
        delivery.route_duration_minutes = (
            int(data["route_duration_minutes"])
            if data.get("route_duration_minutes") not in (None, "") else None
        )
        if delivery.route_duration_minutes is not None and not 1 <= delivery.route_duration_minutes <= 2147483647:
            raise ValueError("Route duration must be between 1 and 2,147,483,647 minutes.")
        delivery.expected_delivery_at = datetime.fromisoformat(str(data["expected_delivery_at"])) if data.get("expected_delivery_at") else None
        if delivery.expected_delivery_at and delivery.expected_delivery_at <= datetime.utcnow():
            raise ValueError("Expected delivery time must be in the future.")
        record_audit("delivery.preparation", target_type="delivery", target_id=delivery.id,
                     details={"delivery_type": delivery_type, "route_type": route_type,
                              "phone_confirmed": confirmed, "logistics_company_id": delivery.logistics_company_id},
                     user=g.api_user)
        db.session.commit()
        return jsonify(_delivery_json(delivery))
    except (ValueError, InvalidOperation, TypeError) as exc:
        db.session.rollback()
        return jsonify({"error": str(exc)}), 400


@api_bp.route("/v1/deliveries/<int:delivery_id>/photos", methods=("POST",))
@require_api_token
def mobile_delivery_photos(delivery_id):
    data = request.get_json(silent=True) or {}
    delivery = Delivery.query.get_or_404(delivery_id)
    if delivery.status != Delivery.STATUS_PENDING:
        return jsonify({"error": "Parcel photographs are locked after dispatch."}), 409
    if delivery.parcels:
        return jsonify({"error": "Upload photographs to the individual customer parcel, not the shared run."}), 409
    kind = str(data.get("kind") or "").strip()
    if kind not in {"opened", "sealed"}:
        return jsonify({"error": "Photo kind must be opened or sealed."}), 400
    try:
        raw, mimetype, decoded = _delivery_image(data.get("image_base64"), str(data.get("mimetype") or ""))
        if kind == "opened":
            delivery.opened_photo_data = raw
            delivery.opened_photo_mimetype = mimetype
        else:
            delivery.sealed_photo_data = raw
            delivery.sealed_photo_mimetype = mimetype
        if delivery.opened_photo_data and delivery.sealed_photo_data:
            from PIL import Image
            with Image.open(io.BytesIO(delivery.opened_photo_data)) as opened_source:
                opened = opened_source.convert("RGB")
            with Image.open(io.BytesIO(delivery.sealed_photo_data)) as sealed_source:
                sealed = sealed_source.convert("RGB")
            delivery.collage_photo_data = _build_delivery_collage(opened, sealed)
            delivery.collage_photo_mimetype = "image/jpeg"
        record_audit("delivery.photo_upload", target_type="delivery", target_id=delivery.id,
                     details={"kind": kind, "collage_ready": bool(delivery.collage_photo_data)},
                     user=g.api_user)
        db.session.commit()
        return jsonify(_delivery_json(delivery))
    except ValueError as exc:
        db.session.rollback()
        return jsonify({"error": str(exc)}), 400


@api_bp.route("/v1/deliveries/<int:delivery_id>/photo/<string:kind>", methods=("GET",))
@require_api_token
def mobile_delivery_photo(delivery_id, kind):
    from flask import send_file
    delivery = Delivery.query.get_or_404(delivery_id)
    photo = {
        "opened": (delivery.opened_photo_data, delivery.opened_photo_mimetype),
        "sealed": (delivery.sealed_photo_data, delivery.sealed_photo_mimetype),
        "collage": (delivery.collage_photo_data, delivery.collage_photo_mimetype),
    }.get(kind)
    if not photo or not photo[0]:
        return jsonify({"error": "Parcel photograph not found."}), 404

    # Rebuild the collage from the saved originals on read. This upgrades
    # previously saved collages to the current close-cropped layout and logo
    # watermark without asking staff to upload the parcel photos again.
    if kind == "collage" and delivery.opened_photo_data and delivery.sealed_photo_data:
        from PIL import Image
        with Image.open(io.BytesIO(delivery.opened_photo_data)) as opened_source:
            opened = opened_source.convert("RGB")
        with Image.open(io.BytesIO(delivery.sealed_photo_data)) as sealed_source:
            sealed = sealed_source.convert("RGB")
        photo_data = _build_delivery_collage(opened, sealed)
        photo_mimetype = "image/jpeg"
    else:
        photo_data, photo_mimetype = photo

    return send_file(io.BytesIO(photo_data), mimetype=photo_mimetype or "image/jpeg",
                     download_name=f"delivery-{delivery.id}-{kind}.jpg", max_age=0)


@api_bp.route("/v1/deliveries/<int:delivery_id>/notification", methods=("GET",))
@require_api_token
def mobile_delivery_notification(delivery_id):
    from urllib.parse import quote
    delivery = Delivery.query.options(selectinload(Delivery.sales)).get_or_404(delivery_id)
    if delivery.parcels:
        return jsonify({"error": "Prepare a separate notification for each customer parcel."}), 409
    if delivery.status != Delivery.STATUS_OUT_FOR_DELIVERY:
        return jsonify({"error": "The customer dispatch notification is available after the parcel has been marked out for delivery."}), 409
    if delivery.sales:
        latest_sale_phone = "".join(ch for ch in str(delivery.sales[0].customer_phone or "") if ch.isdigit())[-10:]
        saved_sale_phone = "".join(ch for ch in str(delivery.customer_sale_phone_snapshot or "") if ch.isdigit())[-10:]
        if latest_sale_phone and latest_sale_phone != saved_sale_phone:
            return jsonify({"error": "The sale's contact number changed. Reconfirm the updated number before notifying the customer."}), 409
    if not delivery.customer_phone_confirmed or not delivery.customer_contact_phone:
        return jsonify({"error": "Confirm the customer's delivery phone number before preparing the notification."}), 400
    if not delivery.opened_photo_data or not delivery.sealed_photo_data or not delivery.collage_photo_data:
        return jsonify({"error": "Upload both opened and sealed parcel photographs before preparing the notification."}), 400
    message = _delivery_notification_message(delivery)
    digits = "".join(ch for ch in delivery.customer_contact_phone if ch.isdigit())
    if len(digits) == 11 and digits.startswith("0"):
        digits = "234" + digits[1:]
    elif len(digits) == 10:
        digits = "234" + digits
    return jsonify({
        "phone": delivery.customer_contact_phone,
        "message": message,
        "whatsapp_url": f"https://wa.me/{digits}?text={quote(message)}",
        "collage_url": f"/api/v1/deliveries/{delivery.id}/photo/collage",
        "can_share_attachment": True,
    })






def _get_run_parcel(delivery_id, parcel_id):
    return DeliveryParcel.query.filter_by(id=parcel_id, delivery_id=delivery_id).first_or_404(), Delivery.query.get_or_404(delivery_id)


@api_bp.route("/v1/deliveries/<int:delivery_id>/parcels", methods=("GET",))
@require_api_token
def mobile_delivery_parcels(delivery_id):
    run = Delivery.query.get_or_404(delivery_id)
    return jsonify([_delivery_parcel_json(p) for p in run.parcels])


@api_bp.route("/v1/deliveries/<int:delivery_id>/parcels/<int:parcel_id>/preparation", methods=("POST",))
@require_api_token
def mobile_delivery_parcel_preparation(delivery_id, parcel_id):
    data = request.get_json(silent=True) or {}
    parcel, run = _get_run_parcel(delivery_id, parcel_id)
    if run.status != Delivery.STATUS_PENDING or parcel.status != DeliveryParcel.STATUS_PENDING:
        return jsonify({"error": "Parcel preparation is locked after dispatch."}), 409
    try:
        phone = str(data.get("customer_contact_phone") or "").strip() or next((s.customer_phone for s in parcel.sales if s.customer_phone), "")
        if not phone: raise ValueError("A customer delivery phone number is required.")
        current = {"".join(ch for ch in str(s.customer_phone or "") if ch.isdigit())[-10:] for s in parcel.sales}
        current.discard("")
        observed = "".join(ch for ch in str(data.get("sale_phone_at_confirmation") or "") if ch.isdigit())[-10:]
        if observed and current and (len(current) != 1 or observed not in current): raise ValueError("The sale phone changed or this parcel contains inconsistent contact numbers. Refresh and reconfirm the latest customer number.")
        confirmed = bool(data.get("customer_phone_confirmed"))
        if confirmed and (not parcel.customer_phone_confirmed or parcel.customer_phone != phone): parcel.customer_phone_confirmed_at = datetime.utcnow()
        if not confirmed: parcel.customer_phone_confirmed_at = None
        parcel.customer_phone, parcel.customer_phone_confirmed = phone[:50], confirmed
        parcel.customer_sale_phone_snapshot = str(data.get("sale_phone_at_confirmation") or phone)[:50]
        parcel.delivery_address = str(data.get("delivery_address") or parcel.delivery_address or "").strip() or None
        weight = _validated_api_decimal(
            data.get("package_weight_kg"), "Package weight",
            minimum=Decimal("0.001"), maximum=Decimal("9999999.999"), decimal_places=3,
        )
        length, width, height = (
            _validated_api_decimal(
                data.get(key), key.replace("_", " ").title(),
                minimum=Decimal("0.01"), maximum=Decimal("99999999.99"), decimal_places=2,
            )
            for key in ("package_length_cm", "package_width_cm", "package_height_cm")
        )
        parcel.package_weight_kg, parcel.package_length_cm, parcel.package_width_cm, parcel.package_height_cm = weight, length, width, height
        parcel.package_dimensions = str(data.get("package_dimensions") or f"{length} x {width} x {height} cm")[:100]
        parcel.remarks = str(data.get("remarks") or "").strip() or None
        parcel.expected_delivery_at = datetime.fromisoformat(str(data["expected_delivery_at"])) if data.get("expected_delivery_at") else None
        if parcel.expected_delivery_at and parcel.expected_delivery_at <= datetime.utcnow(): raise ValueError("Expected delivery time must be in the future.")
        parcel.courier_tracking_number = str(data.get("courier_tracking_number") or "").strip()[:160] or None
        delivery_type = str(data.get("delivery_type") or run.delivery_type or "").strip()
        route_type = str(data.get("route_type") or run.route_type or "").strip()
        if delivery_type not in {"interstate_transport", "intra_city_public_transport", "courier"}: raise ValueError("Choose a valid delivery method for the shared run.")
        if route_type not in {"interstate", "intra_city"}: raise ValueError("Choose the route type for the shared run.")
        if delivery_type == "interstate_transport" and route_type != "interstate": raise ValueError("Interstate transport requires an interstate route.")
        if delivery_type == "intra_city_public_transport" and route_type != "intra_city": raise ValueError("Intra-city public transport requires an intra-city route.")
        if run.delivery_type and run.delivery_type != delivery_type: raise ValueError("All parcels in one delivery run must use the same delivery method.")
        if run.route_type and run.route_type != route_type: raise ValueError("All parcels in one delivery run must use the same route type.")
        run.delivery_type, run.route_type = delivery_type, route_type
        requested_company_id = int(data.get("logistics_company_id") or 0) or None
        if run.logistics_company_id and run.logistics_company_id != requested_company_id: raise ValueError("All parcels in one run must use the same logistics company.")
        run.logistics_company_id = requested_company_id
        if delivery_type == "courier":
            if not parcel.courier_tracking_number: raise ValueError("Enter this parcel’s courier tracking number.")
            company = LogisticsCompany.query.filter_by(id=run.logistics_company_id, is_active=True).first()
            if not company: raise ValueError("Select an active logistics company for courier delivery.")
            run.courier_name, run.courier_phone = company.name, company.contact_phone
            actual = weight
            volumetric_quotes = []
            for rate in company.rates:
                if rate.route_type not in {route_type, "both"}: continue
                chargeable = max(actual, (length * width * height) / Decimal(rate.volumetric_divisor))
                if not chargeable.is_finite() or chargeable > Decimal("9999999.999"):
                    raise ValueError("Courier chargeable weight exceeds the supported parcel limit.")
                if chargeable < Decimal(rate.min_weight_kg or 0): continue
                if rate.max_weight_kg is not None and chargeable > Decimal(rate.max_weight_kg): continue
                volumetric_quotes.append((rate, chargeable))
            if not volumetric_quotes: raise ValueError("No courier rate covers this parcel's chargeable weight and route.")
            rate, chargeable = sorted(volumetric_quotes, key=lambda x: Decimal(x[0].min_weight_kg or 0), reverse=True)[0]
            estimated_charge = (
                Decimal(rate.base_fee or 0) + chargeable * Decimal(rate.price_per_kg or 0)
            ).quantize(Decimal("0.01"))
            if estimated_charge > Decimal("9999999999.99"):
                raise ValueError("Courier quote exceeds the supported charge amount.")
            parcel.courier_chargeable_weight_kg = chargeable.quantize(Decimal("0.001"))
            parcel.courier_estimated_charge = estimated_charge
            run.courier_estimated_charge = sum((Decimal(p.courier_estimated_charge or 0) for p in run.parcels if p.id != parcel.id), Decimal("0")) + parcel.courier_estimated_charge
            run.courier_chargeable_weight_kg = sum((Decimal(p.courier_chargeable_weight_kg or 0) for p in run.parcels if p.id != parcel.id), Decimal("0")) + parcel.courier_chargeable_weight_kg
        else:
            run.logistics_company_id = None
            run.courier_name = None
            run.courier_phone = str(data.get("courier_phone") or run.courier_phone or "").strip() or None
        run.method = company.name if delivery_type == "courier" else ("Interstate transport" if delivery_type == "interstate_transport" else "Intra-city public transport")
        run.handler_origin = str(data.get("handler_origin") or "").strip() or None
        if data.get("route_duration_minutes") not in (None, ""):
            run.route_duration_minutes = int(data["route_duration_minutes"])
            if not 1 <= run.route_duration_minutes <= 2147483647:
                raise ValueError("Route duration must be between 1 and 2,147,483,647 minutes.")
        if data.get("route_distance_km") not in (None, ""):
            run.route_distance_km = _validated_api_decimal(
                data["route_distance_km"], "Route distance",
                minimum=Decimal("0.01"), maximum=Decimal("99999999.99"), decimal_places=2,
            )
        # Courier charge and chargeable weight are server-calculated from the
        # selected company's active rate card; never trust client overrides.
        record_audit("delivery.parcel.preparation", target_type="delivery_parcel", target_id=parcel.id,
            details={"delivery_id": run.id, "phone_confirmed": confirmed, "sale_ids": [s.id for s in parcel.sales]}, user=g.api_user)
        db.session.commit()
        return jsonify(_delivery_parcel_json(parcel))
    except (ValueError, InvalidOperation, TypeError) as exc:
        db.session.rollback(); return jsonify({"error": str(exc)}), 400



@api_bp.route("/v1/delivery-parcels/<int:parcel_id>/label.pdf", methods=("GET",))
@require_api_token
def mobile_delivery_parcel_label_pdf(parcel_id):
    from types import SimpleNamespace
    from flask import send_file
    from app.services.labels import label_ready, generate_label_pdf
    parcel = DeliveryParcel.query.get_or_404(parcel_id)
    label_record = SimpleNamespace(
        package_weight_kg=parcel.package_weight_kg,
        package_dimensions=parcel.package_dimensions,
        sales=list(parcel.sales),
        shipped_at=parcel.shipped_at,
        delivery_address=parcel.delivery_address,
        remarks=parcel.remarks,
    )
    if not label_ready(label_record):
        return jsonify({"error": "Enter this customer's actual parcel weight and dimensions before generating the label."}), 400
    pdf = generate_label_pdf(label_record)
    order = parcel.sales[0].order_id if parcel.sales else str(parcel.id)
    return send_file(pdf, mimetype="application/pdf", as_attachment=True, download_name=f"label-{order}.pdf")


@api_bp.route("/v1/delivery-parcels/<int:parcel_id>/photos", methods=("POST",))
@require_api_token
def mobile_delivery_parcel_photos(parcel_id):
    parcel = DeliveryParcel.query.get_or_404(parcel_id)
    if parcel.status != DeliveryParcel.STATUS_PENDING or parcel.delivery.status != Delivery.STATUS_PENDING:
        return jsonify({"error": "Parcel photographs are locked after dispatch."}), 409
    data = request.get_json(silent=True) or {}
    kind = str(data.get("kind") or "").strip()
    if kind not in {"opened", "sealed"}: return jsonify({"error": "Photo kind must be opened or sealed."}), 400
    try:
        raw, mimetype, _ = _delivery_image(data.get("image_base64"), str(data.get("mimetype") or ""))
        if kind == "opened": parcel.opened_photo_data, parcel.opened_photo_mimetype = raw, mimetype
        else: parcel.sealed_photo_data, parcel.sealed_photo_mimetype = raw, mimetype
        if parcel.opened_photo_data and parcel.sealed_photo_data:
            from PIL import Image
            with Image.open(io.BytesIO(parcel.opened_photo_data)) as a: opened = a.convert("RGB")
            with Image.open(io.BytesIO(parcel.sealed_photo_data)) as b: sealed = b.convert("RGB")
            parcel.collage_photo_data, parcel.collage_photo_mimetype = _build_delivery_collage(opened, sealed), "image/jpeg"
        record_audit("delivery.parcel.photo_upload", target_type="delivery_parcel", target_id=parcel.id,
            details={"kind": kind, "collage_ready": bool(parcel.collage_photo_data)}, user=g.api_user)
        db.session.commit()
        return jsonify(_delivery_parcel_json(parcel))
    except ValueError as exc:
        db.session.rollback(); return jsonify({"error": str(exc)}), 400


@api_bp.route("/v1/delivery-parcels/<int:parcel_id>/photo/<string:kind>", methods=("GET",))
@require_api_token
def mobile_delivery_parcel_photo(parcel_id, kind):
    from flask import send_file
    parcel = DeliveryParcel.query.get_or_404(parcel_id)
    photo = {"opened": (parcel.opened_photo_data, parcel.opened_photo_mimetype), "sealed": (parcel.sealed_photo_data, parcel.sealed_photo_mimetype), "collage": (parcel.collage_photo_data, parcel.collage_photo_mimetype)}.get(kind)
    if not photo or not photo[0]: return jsonify({"error": "Customer parcel photograph not found."}), 404
    return send_file(io.BytesIO(photo[0]), mimetype=photo[1] or "image/jpeg", download_name=f"parcel-{parcel.id}-{kind}.jpg", max_age=0)


def _validate_individual_parcel_dispatch(parcel, run):
    if not parcel.package_weight_kg or parcel.package_weight_kg <= 0 or not parcel.package_dimensions: raise ValueError("Record this customer's actual parcel weight and dimensions before dispatch.")
    if not parcel.opened_photo_data or not parcel.sealed_photo_data or not parcel.collage_photo_data: raise ValueError("Upload opened and sealed photographs for this customer's parcel before dispatch.")
    if not parcel.customer_phone_confirmed or not parcel.customer_phone: raise ValueError("Confirm this customer's delivery phone before dispatch.")
    latest = {"".join(ch for ch in str(s.customer_phone or "") if ch.isdigit())[-10:] for s in parcel.sales}
    latest.discard("")
    saved = "".join(ch for ch in str(parcel.customer_sale_phone_snapshot or "") if ch.isdigit())[-10:]
    if latest and (len(latest) != 1 or saved not in latest): raise ValueError("This customer's sale phone changed or sales have inconsistent contact numbers. Reconfirm before dispatch.")
    if not parcel.expected_delivery_at and not run.route_duration_minutes: raise ValueError("Enter an estimated delivery time before dispatch.")
    if run.delivery_type not in {"interstate_transport", "intra_city_public_transport", "courier"}: raise ValueError("Choose the delivery method for this run before dispatch.")
    if run.delivery_type == "courier" and not parcel.courier_tracking_number: raise ValueError("Enter this parcel’s courier tracking number before dispatch.")


@api_bp.route("/v1/deliveries/<int:delivery_id>/parcels/<int:parcel_id>/status", methods=("POST",))
@require_api_token
def mobile_delivery_parcel_status(delivery_id, parcel_id):
    data = request.get_json(silent=True) or {}
    parcel, run = _get_run_parcel(delivery_id, parcel_id)
    status = str(data.get("status") or "").strip()
    allowed = {DeliveryParcel.STATUS_PENDING, DeliveryParcel.STATUS_OUT_FOR_DELIVERY, DeliveryParcel.STATUS_DELIVERED, DeliveryParcel.STATUS_RETURN_IN_PROGRESS, DeliveryParcel.STATUS_RETURNED}
    if status not in allowed: return jsonify({"error": "Invalid parcel status."}), 400
    old, old_run_status, now = parcel.status, run.status, datetime.utcnow()
    try:
        if status == DeliveryParcel.STATUS_OUT_FOR_DELIVERY:
            if old != DeliveryParcel.STATUS_PENDING: raise ValueError("Only a pending parcel can be dispatched.")
            _validate_individual_parcel_dispatch(parcel, run)
        elif status == DeliveryParcel.STATUS_DELIVERED and old != DeliveryParcel.STATUS_OUT_FOR_DELIVERY: raise ValueError("This parcel must be out for delivery first.")
        elif status == DeliveryParcel.STATUS_RETURN_IN_PROGRESS:
            if old != DeliveryParcel.STATUS_DELIVERED or not parcel.delivered_at or now > parcel.delivered_at + timedelta(days=7): raise ValueError("Returns are only available within seven days of this parcel's confirmed delivery.")
        elif status == DeliveryParcel.STATUS_RETURNED and old != DeliveryParcel.STATUS_RETURN_IN_PROGRESS: raise ValueError("This parcel must be Return in Progress first.")
        for field in ("recipient_name", "proof_reference", "failure_reason"):
            if field in data: setattr(parcel, field, str(data.get(field) or "").strip() or None)
        if status == DeliveryParcel.STATUS_DELIVERED and (not parcel.recipient_name or not parcel.proof_reference): raise ValueError("Recipient name and proof reference are required for this parcel.")
        parcel.status = status
        if status == DeliveryParcel.STATUS_OUT_FOR_DELIVERY: parcel.shipped_at = now
        if status == DeliveryParcel.STATUS_DELIVERED: parcel.delivered_at = now
        if status == DeliveryParcel.STATUS_RETURNED: parcel.returned_at = now
        if old != status:
            db.session.add(DeliveryParcelStatusEvent(parcel_id=parcel.id, from_status=old, to_status=status,
                note=str(data.get("history_note") or parcel.failure_reason or "").strip() or None, changed_by_user_id=g.api_user.id, created_at=now))
        for sale in parcel.sales:
            if status == DeliveryParcel.STATUS_OUT_FOR_DELIVERY: sale.order_status = "Shipped"
            elif status == DeliveryParcel.STATUS_DELIVERED: sale.order_status = "Delivered"
            elif status == DeliveryParcel.STATUS_RETURNED:
                from app.services.profit_allocations import reverse_sale_allocation
                reverse_sale_allocation(sale, "returned")
                sale.order_status = "Returned"
        parcels = list(run.parcels)
        if parcels and all(p.status == DeliveryParcel.STATUS_DELIVERED for p in parcels): run.status, run.delivered_at = Delivery.STATUS_DELIVERED, now
        elif parcels and all(p.status == DeliveryParcel.STATUS_RETURNED for p in parcels): run.status, run.returned_at = Delivery.STATUS_RETURNED, now
        elif parcels and all(p.status != DeliveryParcel.STATUS_PENDING for p in parcels): run.status, run.shipped_at = Delivery.STATUS_OUT_FOR_DELIVERY, run.shipped_at or now
        if run.status != old_run_status:
            db.session.add(DeliveryStatusEvent(delivery_id=run.id, from_status=old_run_status, to_status=run.status,
                note="Run progress updated from individual parcel statuses.", changed_by_user_id=g.api_user.id, created_at=now))
        record_audit("delivery.parcel.status", target_type="delivery_parcel", target_id=parcel.id,
            details={"delivery_id": run.id, "from": old, "to": status, "sale_ids": [s.id for s in parcel.sales]}, user=g.api_user)
        db.session.commit()
        return jsonify(_delivery_parcel_json(parcel))
    except ValueError as exc:
        db.session.rollback(); return jsonify({"error": str(exc)}), 400



@api_bp.route("/v1/delivery-notifications/<int:notification_id>/result", methods=("POST",))
@require_api_token
def mobile_delivery_notification_result(notification_id):
    notification = DeliveryNotification.query.get_or_404(notification_id)
    data = request.get_json(silent=True) or {}
    status = str(data.get("status") or "").strip().lower()
    if status not in {"opened", "sent", "failed"}:
        return jsonify({"error": "Notification result must be opened, sent or failed."}), 400
    notification.status = status
    notification.error = str(data.get("error") or "").strip()[:500] or None
    db.session.commit()
    return jsonify({"id": notification.id, "parcel_id": notification.parcel_id,
        "status": notification.status, "error": notification.error})



@api_bp.route("/v1/delivery-parcels/<int:parcel_id>/contact-confirmation", methods=("POST",))
@require_api_token
def mobile_delivery_parcel_contact_confirmation(parcel_id):
    parcel = DeliveryParcel.query.get_or_404(parcel_id)
    if parcel.status != DeliveryParcel.STATUS_OUT_FOR_DELIVERY:
        return jsonify({"error": "Contact reconfirmation is available after this parcel is dispatched."}), 409
    data = request.get_json(silent=True) or {}
    phone = str(data.get("customer_contact_phone") or "").strip()
    if not phone or not bool(data.get("customer_phone_confirmed")):
        return jsonify({"error": "Enter the number confirmed directly with the customer."}), 400
    current = {"".join(ch for ch in str(s.customer_phone or "") if ch.isdigit())[-10:] for s in parcel.sales}
    current.discard("")
    observed = "".join(ch for ch in str(data.get("sale_phone_at_confirmation") or "") if ch.isdigit())[-10:]
    if current and (len(current) != 1 or observed not in current):
        return jsonify({"error": "Refresh the parcel. Its sales have changed or contain inconsistent contact numbers."}), 409
    previous_phone = parcel.customer_phone
    parcel.customer_phone = phone[:50]
    parcel.customer_sale_phone_snapshot = str(data.get("sale_phone_at_confirmation") or "").strip()[:50] or None
    parcel.customer_phone_confirmed = True
    parcel.customer_phone_confirmed_at = datetime.utcnow()
    record_audit("delivery.parcel.contact_reconfirmed", target_type="delivery_parcel", target_id=parcel.id,
        details={"previous_phone": previous_phone, "new_phone": parcel.customer_phone,
                 "sale_ids": [sale.id for sale in parcel.sales]}, user=g.api_user)
    db.session.commit()
    return jsonify(_delivery_parcel_json(parcel))


@api_bp.route("/v1/delivery-parcels/<int:parcel_id>/notification", methods=("GET",))
@require_api_token
def mobile_delivery_parcel_notification(parcel_id):
    from urllib.parse import quote
    parcel = DeliveryParcel.query.get_or_404(parcel_id)
    run = parcel.delivery
    if parcel.status != DeliveryParcel.STATUS_OUT_FOR_DELIVERY: return jsonify({"error": "Notify this customer after their parcel is Out for Delivery."}), 409
    latest = {"".join(ch for ch in str(s.customer_phone or "") if ch.isdigit())[-10:] for s in parcel.sales}
    saved = "".join(ch for ch in str(parcel.customer_sale_phone_snapshot or "") if ch.isdigit())[-10:]
    if latest and (len(latest) != 1 or saved not in latest): return jsonify({"error": "The sale phone changed or order contacts differ. Reconfirm before notification."}), 409
    if not parcel.customer_phone_confirmed or not parcel.customer_phone or not parcel.collage_photo_data: return jsonify({"error": "Confirm this customer's phone and upload both parcel photographs before notification."}), 400
    company = run.logistics_company
    numbers = ", ".join(dict.fromkeys(str(s.order_id) for s in parcel.sales if s.order_id)) or "N/A"
    lines = [f"Sales number: {numbers}.", f"Hello {parcel.customer_name or 'Customer'}, your parcel is on its way.", f"Delivery method: {company.name if company else 'Public transport'}."]
    if company and parcel.courier_tracking_number: lines.append(f"Tracking number: {parcel.courier_tracking_number}.")
    elif not company and run.courier_phone: lines.append(f"Courier phone: {run.courier_phone}.")
    if parcel.expected_delivery_at:
        local = parcel.expected_delivery_at.replace(tzinfo=ZoneInfo("UTC")).astimezone(ZoneInfo("Africa/Lagos"))
        lines.append("Estimated delivery: " + local.strftime("%d %b %Y, %I:%M %p") + ".")
    elif company: lines.append("Estimated delivery: 1–5 days from now.")
    elif run.route_duration_minutes: lines.append(f"Estimated delivery: about {run.route_duration_minutes} minutes; please allow for traffic and handover delays.")
    else: lines.append("Estimated delivery: Please contact the courier for an update.")
    lines.append("Please keep your phone available for the courier.")
    message = "\n".join(lines)
    digits = "".join(ch for ch in parcel.customer_phone if ch.isdigit())
    if len(digits) == 11 and digits.startswith("0"): digits = "234" + digits[1:]
    elif len(digits) == 10: digits = "234" + digits
    previous = DeliveryNotification.query.filter_by(parcel_id=parcel.id).order_by(DeliveryNotification.attempt_number.desc()).first()
    notification = DeliveryNotification(parcel_id=parcel.id, recipient_phone=parcel.customer_phone, message=message,
        attempt_number=(previous.attempt_number + 1 if previous else 1), created_by_user_id=g.api_user.id)
    db.session.add(notification); db.session.commit()
    return jsonify({"notification_id": notification.id, "phone": parcel.customer_phone, "message": message,
        "whatsapp_url": f"https://wa.me/{digits}?text={quote(message)}", "collage_url": f"/api/v1/delivery-parcels/{parcel.id}/photo/collage",
        "can_share_attachment": True, "attempt_number": notification.attempt_number})



@api_bp.route("/v1/sales/journey", methods=("POST",))
@require_api_token
def mobile_update_journey():
    data = request.get_json(silent=True) or {}
    try:
        op, existing = _mobile_operation(data)
        if existing:
            return _mobile_replay(existing)
        ids = [int(x) for x in (data.get("sale_ids") or [])]
        if not ids:
            raise ValueError("Select at least one sale.")
        stage = str(data.get("stage") or "").strip()
        sales = Sale.query.filter(Sale.id.in_(ids)).all()
        found_ids = {sale.id for sale in sales}
        missing_ids = [sale_id for sale_id in ids if sale_id not in found_ids]
        if missing_ids:
            raise ValueError(
                "One or more selected sales were not found: "
                + ", ".join(str(x) for x in missing_ids)
                + "."
            )
        updated, unchanged, skipped = set_manual_stage_bulk(sales, stage, user_id=g.api_user.id)
        if updated:
            changed_ids = [
                sale.id
                for sale in sales
                if sale.id in found_ids
            ]
            record_audit(
                "journey.update",
                target_type="sale",
                target_id=",".join(str(x) for x in changed_ids),
                details={"stage": stage, "sale_ids": [x.id for x in sales], "updated": updated},
                user=g.api_user,
            )
        payload = {"updated": updated, "unchanged": unchanged, "skipped": skipped, "sales": [_journey_json(s) for s in sales]}
        return _mobile_finish(op, "update_journey", 200, payload)
    except (TypeError, ValueError, JourneyError) as e:
        db.session.rollback()
        return jsonify({"error": str(e)}), 400


@api_bp.route("/v1/shipping", methods=("GET",))
@require_api_token
def mobile_shipping():
    q=Shipping.query.join(Sale,Shipping.sale_id==Sale.id);tracking=str(request.args.get('tracking_number') or '').strip();state=str(request.args.get('state') or '').strip()
    if tracking:q=q.filter(Shipping.tracking_number.ilike(f'%{tracking}%'))
    if state:q=q.filter(Sale.customer_state.ilike(f'%{state}%'))
    return jsonify([_shipping_json(x) for x in q.order_by(Shipping.id.desc()).all()])


@api_bp.route("/v1/shipping", methods=("POST",))
@require_api_token
def mobile_create_shipping():
    data=request.get_json(silent=True) or {}
    try:
        op,existing=_mobile_operation(data)
        if existing:return _mobile_replay(existing)
        sale=Sale.query.get(int(data['sale_id']))
        if not sale:raise ValueError('Sale not found.')
        if sale.order_status!='Packed':raise ValueError("Sale must be Packed before shipping.")
        if sale.shipping:raise ValueError('This sale already has a shipment.')
        cbm=sum((i.line_cbm or Decimal('0')) for i in sale.items);actual=sum(((i.product.actual_weight_kg if i.product else Decimal('0')) or Decimal('0'))*i.qty for i in sale.items);vol=sum((i.line_volumetric_kg or Decimal('0')) for i in sale.items)
        s=Shipping(sale_id=sale.id,courier=str(data.get('courier') or '').strip(),tracking_number=str(data.get('tracking_number') or '').strip(),total_cbm=cbm,chargeable_weight_kg=max(actual,vol),shipping_status='Shipped',shipped_at=datetime.utcnow(),notes=str(data.get('notes') or '').strip() or None)
        db.session.add(s);sale.order_status='Shipped';db.session.flush()
        record_audit("shipping.create", target_type="shipping", target_id=s.id,
                     details={"sale_id": sale.id, "source": "api"}, user=g.api_user)
        return _mobile_finish(op,'create_shipping',201,_shipping_json(s))
    except (TypeError, ValueError, KeyError) as e:
        db.session.rollback();return jsonify({'error':str(e)}),400


@api_bp.route("/v1/shipping/<int:shipping_id>", methods=("POST","PUT","PATCH"))
@require_api_token
def mobile_update_shipping(shipping_id):
    data=request.get_json(silent=True) or {}
    try:
        op,existing=_mobile_operation(data)
        if existing:return _mobile_replay(existing)
        s=Shipping.query.get_or_404(shipping_id)
        for f in ('courier','tracking_number','notes'):
            if f in data:setattr(s,f,str(data[f] or '').strip() or None)
        if data.get('shipping_status'):
            st=str(data['shipping_status'])
            if st not in {'Processing','Shipped','In Transit','Delivered'}:raise ValueError('Invalid shipping status.')
            s.shipping_status=st
            if st=='Shipped' and not s.shipped_at:s.shipped_at=datetime.utcnow()
            if st=='Delivered':
                s.delivered_at=datetime.utcnow();sale=Sale.query.get(s.sale_id)
                if sale:sale.order_status='Delivered'
        record_audit("shipping.update", target_type="shipping", target_id=s.id,
                     details={"sale_id": s.sale_id, "source": "api"}, user=g.api_user)
        return _mobile_finish(op,'update_shipping',200,_shipping_json(s))
    except ValueError as e:
        db.session.rollback();return jsonify({'error':str(e)}),400


@api_bp.route("/v1/courier-rates", methods=("GET",))
@require_api_token
def mobile_courier_rates():return jsonify([_rate_json(x) for x in CourierRate.query.order_by(CourierRate.state).all()])

@api_bp.route("/v1/courier-rates", methods=("POST",))
@require_api_token
@require_admin_api
def mobile_create_courier_rate():
    data=request.get_json(silent=True) or {}
    try:
        op,existing=_mobile_operation(data)
        if existing:return _mobile_replay(existing)
        state = str(data.get("state") or "").strip()
        if not state or len(state) > 100:
            raise ValueError("Enter a state or territory name of no more than 100 characters.")
        rate = _validated_monthly_rate(data.get("rate_per_cbm"), "Courier rate")
        r = CourierRate(state=state, rate_per_cbm=rate)
        db.session.add(r)
        db.session.flush()
        record_audit("rate.courier.create", target_type="courier_rate", target_id=r.id,
                     details={"state": r.state, "source": "api"}, user=g.api_user)
        return _mobile_finish(op,'create_courier_rate',201,_rate_json(r))
    except (ValueError,InvalidOperation) as e:db.session.rollback();return jsonify({'error':str(e)}),400

@api_bp.route("/v1/courier-rates/<int:rate_id>", methods=("PUT","PATCH","DELETE"))
@require_api_token
@require_admin_api
def mobile_update_courier_rate(rate_id):
    data=request.get_json(silent=True) or {}
    try:
        op,existing=_mobile_operation(data)
        if existing:return _mobile_replay(existing)
        r=CourierRate.query.get_or_404(rate_id)
        if request.method=='DELETE':
            record_audit("rate.courier.delete", target_type="courier_rate", target_id=r.id,
                         details={"state": r.state, "source": "api"}, user=g.api_user)
            db.session.delete(r);payload={'ok':True,'id':rate_id}
        else:
            if "state" in data:
                state = str(data["state"] or "").strip()
                if not state or len(state) > 100:
                    raise ValueError("Enter a state or territory name of no more than 100 characters.")
                r.state = state
            if "rate_per_cbm" in data:
                r.rate_per_cbm = _validated_monthly_rate(data["rate_per_cbm"], "Courier rate")
            record_audit("rate.courier.update", target_type="courier_rate", target_id=r.id,
                         details={"state": r.state, "source": "api"}, user=g.api_user)
            payload=_rate_json(r)
        return _mobile_finish(op,'update_courier_rate',200,payload)
    except (ValueError,InvalidOperation) as e:db.session.rollback();return jsonify({'error':str(e)}),400

def _validated_monthly_rate(raw_value, label):
    """Validate a monthly NGN freight rate against Numeric(12, 2)."""
    try:
        value = Decimal(str(raw_value))
    except (InvalidOperation, TypeError, ValueError):
        raise ValueError(f"{label} must be a valid number.")
    if not value.is_finite():
        raise ValueError(f"{label} must be a finite number.")
    if value < 0 or value > Decimal("9999999999.99"):
        raise ValueError(f"{label} must be between 0 and 9,999,999,999.99.")
    if value.quantize(Decimal("0.01"), rounding=ROUND_HALF_UP) != value:
        raise ValueError(f"{label} cannot have more than two decimal places.")
    return value


def _validated_api_decimal(raw_value, label, *, minimum, maximum, decimal_places):
    """Validate finite decimal API input before arithmetic or database writes."""
    try:
        value = Decimal(str(raw_value))
    except (InvalidOperation, TypeError, ValueError):
        raise ValueError(f"{label} must be a valid number.")
    if not value.is_finite() or value < minimum or value > maximum:
        raise ValueError(f"{label} must be between {minimum} and {maximum}.")
    quantum = Decimal(1).scaleb(-decimal_places)
    if value.quantize(quantum, rounding=ROUND_HALF_UP) != value:
        raise ValueError(f"{label} cannot have more than {decimal_places} decimal places.")
    return value


@api_bp.route("/v1/monthly-air-rates", methods=("GET",))
@require_api_token
def mobile_monthly_air_rates():
    return jsonify([
        {"id": x.id, "month": x.month.isoformat() if x.month else None,
         "rate_type": x.rate_type or "normal", "rate_per_kg": float(x.rate_per_kg)}
        for x in MonthlyAirRate.query.order_by(MonthlyAirRate.month.desc(), MonthlyAirRate.rate_type.asc()).all()
    ])

@api_bp.route("/v1/monthly-air-rates", methods=("POST",))
@require_api_token
@require_admin_api
def mobile_create_monthly_air_rate():
    data = request.get_json(silent=True) or {}
    try:
        op, existing = _mobile_operation(data)
        if existing:
            return _mobile_replay(existing)
        rate_type = str(data.get("rate_type") or "normal").strip().lower()
        if rate_type not in MonthlyAirRate.TYPES:
            raise ValueError("Choose Normal Air or Express Air.")
        # Month is assigned by the server in Nigeria time; handlers never type dates.
        month = datetime.now(ZoneInfo("Africa/Lagos")).date().replace(day=1)
        rate = _validated_monthly_rate(data.get("rate_per_kg"), "Air rate")
        row = MonthlyAirRate.query.filter_by(month=month, rate_type=rate_type).first()
        action = "rate.air.update" if row else "rate.air.create"
        if row:
            row.rate_per_kg = rate
        else:
            row = MonthlyAirRate(month=month, rate_type=rate_type, rate_per_kg=rate)
            db.session.add(row)
        db.session.flush()
        record_audit(action, target_type="monthly_air_rate", target_id=row.id,
                     details={"month": row.month.isoformat(), "rate_type": rate_type, "source": "api"}, user=g.api_user)
        payload = {"id": row.id, "month": row.month.isoformat(), "rate_type": row.rate_type, "rate_per_kg": float(row.rate_per_kg)}
        return _mobile_finish(op, "create_monthly_air_rate", 200 if action.endswith("update") else 201, payload)
    except (ValueError, InvalidOperation) as e:
        db.session.rollback()
        return jsonify({"error": str(e)}), 400

@api_bp.route("/v1/monthly-air-rates/<int:rate_id>", methods=("PUT","PATCH","DELETE"))
@require_api_token
@require_admin_api
def mobile_update_monthly_air_rate(rate_id):
    data = request.get_json(silent=True) or {}
    try:
        op, existing = _mobile_operation(data)
        if existing:
            return _mobile_replay(existing)
        row = MonthlyAirRate.query.get_or_404(rate_id)
        if request.method == "DELETE":
            record_audit("rate.air.delete", target_type="monthly_air_rate", target_id=row.id,
                         details={"month": row.month.isoformat(), "rate_type": row.rate_type, "source": "api"}, user=g.api_user)
            db.session.delete(row)
            payload = {"ok": True, "id": rate_id}
        else:
            if "rate_type" in data:
                new_type = str(data["rate_type"]).strip().lower()
                if new_type not in MonthlyAirRate.TYPES:
                    raise ValueError("Choose Normal Air or Express Air.")
                row.rate_type = new_type
            if "rate_per_kg" in data:
                row.rate_per_kg = _validated_monthly_rate(data["rate_per_kg"], "Air rate")
            record_audit("rate.air.update", target_type="monthly_air_rate", target_id=row.id,
                         details={"month": row.month.isoformat(), "rate_type": row.rate_type, "source": "api"}, user=g.api_user)
            payload = {"id": row.id, "month": row.month.isoformat(), "rate_type": row.rate_type, "rate_per_kg": float(row.rate_per_kg)}
        return _mobile_finish(op, "update_monthly_air_rate", 200, payload)
    except (ValueError, InvalidOperation) as e:
        db.session.rollback()
        return jsonify({"error": str(e)}), 400

@api_bp.route("/v1/monthly-shipping-rates", methods=("GET",))
@require_api_token
def mobile_monthly_rates():return jsonify([_monthly_rate_json(x) for x in MonthlyShippingRate.query.order_by(MonthlyShippingRate.month.desc()).all()])

@api_bp.route("/v1/monthly-shipping-rates", methods=("POST",))
@require_api_token
@require_admin_api
def mobile_create_monthly_rate():
    data=request.get_json(silent=True) or {}
    try:
        op,existing=_mobile_operation(data)
        if existing:return _mobile_replay(existing)
        month=datetime.now(ZoneInfo('Africa/Lagos')).date().replace(day=1);rate=_validated_monthly_rate(data.get('rate_per_cbm'), 'Sea rate')
        r=MonthlyShippingRate.query.filter_by(month=month).first()
        action="rate.sea.update" if r else "rate.sea.create"
        if r: r.rate_per_cbm=rate
        else: r=MonthlyShippingRate(month=month,rate_per_cbm=rate);db.session.add(r)
        db.session.flush()
        record_audit(action, target_type="monthly_shipping_rate", target_id=r.id,
                     details={"month": r.month.isoformat(), "source": "api"}, user=g.api_user)
        return _mobile_finish(op,'create_monthly_rate',200 if action.endswith("update") else 201,_monthly_rate_json(r))
    except (ValueError,InvalidOperation) as e:db.session.rollback();return jsonify({'error':str(e)}),400

@api_bp.route("/v1/monthly-shipping-rates/<int:rate_id>", methods=("PUT","PATCH","DELETE"))
@require_api_token
@require_admin_api
def mobile_update_monthly_rate(rate_id):
    data=request.get_json(silent=True) or {}
    try:
        op,existing=_mobile_operation(data)
        if existing:return _mobile_replay(existing)
        r=MonthlyShippingRate.query.get_or_404(rate_id)
        if request.method=='DELETE':
            record_audit("rate.sea.delete", target_type="monthly_shipping_rate", target_id=r.id,
                         details={"month": r.month.isoformat(), "source": "api"}, user=g.api_user)
            db.session.delete(r);payload={'ok':True,'id':rate_id}
        else:
            if 'month' in data:r.month=date.fromisoformat(str(data['month'])[:10]).replace(day=1)
            if 'rate_per_cbm' in data:r.rate_per_cbm=_validated_monthly_rate(data['rate_per_cbm'], 'Sea rate')
            record_audit("rate.sea.update", target_type="monthly_shipping_rate", target_id=r.id,
                         details={"month": r.month.isoformat(), "source": "api"}, user=g.api_user)
            payload=_monthly_rate_json(r)
        return _mobile_finish(op,'update_monthly_rate',200,payload)
    except (ValueError,InvalidOperation) as e:db.session.rollback();return jsonify({'error':str(e)}),400


def _settings_json(s):
    return {
        'id': s.id, 'label_width_mm': s.label_width_mm, 'label_height_mm': s.label_height_mm,
        'business_name': s.business_name, 'business_phone': s.business_phone,
        'instagram_handle': s.instagram_handle,
        'business_address': s.business_address,
        'bank_name': s.bank_name, 'bank_account_number': s.bank_account_number,
        'bank_account_name': s.bank_account_name,
        'shipping_rate_per_kg': float(s.shipping_rate_per_kg) if s.shipping_rate_per_kg is not None else 1115.0,
        'has_logo': bool(s.logo_data), 'logo_mimetype': s.logo_mimetype,
    }


@api_bp.route("/v1/settings", methods=("GET",))
@require_api_token
def mobile_settings_get():
    from app.services.settings import get_settings
    return jsonify(_settings_json(get_settings()))

@api_bp.route("/v1/settings", methods=("POST","PUT","PATCH"))
@require_api_token
@require_admin_api
def mobile_settings_update():
    from app.services.settings import get_settings
    data=request.get_json(silent=True) or {}
    try:
        op,existing=_mobile_operation(data)
        if existing:return _mobile_replay(existing)
        s=get_settings()
        for f in ('business_name','business_phone','instagram_handle','business_address','bank_name','bank_account_number','bank_account_name'):
            if f in data:setattr(s,f,str(data[f] or '').strip() or None)
        for f in ('label_width_mm','label_height_mm'):
            if f in data:setattr(s,f,int(data[f]))
        if str(data.get('shipping_rate_per_kg') if data.get('shipping_rate_per_kg') is not None else '').strip():
            try:kg=Decimal(str(data['shipping_rate_per_kg']).replace(',','').strip())
            except InvalidOperation:raise ValueError('Per-kg shipping rate must be a number.')
            if kg<0:raise ValueError('Per-kg shipping rate cannot be negative.')
            s.shipping_rate_per_kg=kg
        if data.get('logo_base64'):
            import base64
            s.logo_data=base64.b64decode(data['logo_base64']);s.logo_mimetype=str(data.get('logo_mimetype') or 'image/png')
        record_audit(
            "settings.update",
            target_type="app_settings",
            target_id=s.id,
            details={"source": "api"},
            user=g.api_user,
        )
        payload=_settings_json(s)
        return _mobile_finish(op,'update_settings',200,payload)
    except (ValueError,TypeError) as e:db.session.rollback();return jsonify({'error':str(e)}),400


def _profile_json(user):
    return {
        "id": user.id,
        "username": user.username,
        "role": user.role,
        "is_admin": user.is_admin,
        "is_primary_admin": user.is_primary_admin,
        "is_active": user.is_active,
        "created_at": user.created_at.isoformat() if user.created_at else None,
        "has_profile_photo": bool(user.profile_photo_data),
        "profile_photo_url": (
            f"/api/v1/users/{user.id}/avatar" if user.profile_photo_data else None
        ),
    }


@api_bp.route("/v1/profile", methods=("GET", "PUT", "PATCH"))
@require_api_token
def mobile_profile():
    if request.method == "GET":
        return jsonify(_profile_json(g.api_user))

    data = request.get_json(silent=True) or {}
    username = str(data.get("username") or "").strip()
    if not username:
        return jsonify({"error": "Username is required."}), 400
    if len(username) > 50:
        return jsonify({"error": "Username is too long."}), 400

    existing = User.query.filter(
        User.username == username,
        User.id != g.api_user.id,
    ).first()
    if existing:
        return jsonify({"error": "Username already exists."}), 400

    user = g.api_user
    user.username = username

    if "password" in data and str(data.get("password") or ""):
        password = str(data.get("password"))
        if len(password) < 8:
            return jsonify({"error": "Password must be at least 8 characters."}), 400
        user.password_hash = generate_password_hash(password)
        user.biometric_credential_hash = None
        user.api_token = None
        user.api_last_activity_at = None
        _revoke_user_api_sessions(user.id)
        record_audit(
            "password.change",
            target_type="user",
            target_id=user.id,
            details={"source": "profile_api"},
            user=user,
        )
        # The caller must sign in again after changing the password.
        db.session.commit()
        return jsonify({
            "reauth_required": True,
            "profile": _profile_json(user),
        })

    if "profile_photo_base64" in data:
        encoded = str(data.get("profile_photo_base64") or "").strip()
        if encoded:
            try:
                raw = base64.b64decode(encoded, validate=True)
                if len(raw) > 4 * 1024 * 1024:
                    raise ValueError("Profile photo is too large.")
                from PIL import Image
                image = Image.open(io.BytesIO(raw)).convert("RGB")
                image.thumbnail((256, 256), Image.Resampling.LANCZOS)
                out = io.BytesIO()
                image.save(out, format="JPEG", quality=72, optimize=True)
                photo = out.getvalue()
                if len(photo) > 220 * 1024:
                    out = io.BytesIO()
                    image.save(out, format="JPEG", quality=58, optimize=True)
                    photo = out.getvalue()
                user.profile_photo_data = photo
                user.profile_photo_mimetype = "image/jpeg"
                user.profile_photo_updated_at = datetime.utcnow()
            except ValueError as exc:
                db.session.rollback()
                return jsonify({"error": str(exc)}), 400
            except Exception:
                db.session.rollback()
                return jsonify({"error": "The profile photo is not a valid image."}), 400
        else:
            user.profile_photo_data = None
            user.profile_photo_mimetype = None
            user.profile_photo_updated_at = None

    record_audit(
        "profile.update",
        target_type="user",
        target_id=user.id,
        details={"source": "mobile", "profile_photo_changed": "profile_photo_base64" in data},
        user=user,
    )
    db.session.commit()
    return jsonify(_profile_json(user))


@api_bp.route("/v1/users/<int:user_id>/avatar", methods=("GET",))
@require_api_token
def mobile_user_avatar(user_id):
    user = User.query.get_or_404(user_id)
    if not user.profile_photo_data:
        return jsonify({"error": "This user has no profile photo."}), 404
    from flask import Response
    response = Response(
        user.profile_photo_data,
        mimetype=user.profile_photo_mimetype or "image/jpeg",
    )
    response.headers["Cache-Control"] = "private, max-age=86400"
    return response


@api_bp.route("/v1/users", methods=("GET",))
@require_api_token
@require_admin_api
def mobile_users():
    return jsonify([{
        'id': u.id, 'username': u.username, 'role': u.role,
        'is_admin': u.is_admin, 'is_primary_admin': u.is_primary_admin,
        'is_active': u.is_active,
        'created_at': u.created_at.isoformat() if u.created_at else None,
        'has_profile_photo': bool(u.profile_photo_data),
        'profile_photo_url': f"/api/v1/users/{u.id}/avatar" if u.profile_photo_data else None,
    } for u in User.query.filter(User.is_system.is_(False)).order_by(User.username).all()])

@api_bp.route("/v1/users", methods=("POST",))
@require_api_token
@require_admin_api
def mobile_create_user():
    data=request.get_json(silent=True) or {}
    try:
        op,existing=_mobile_operation(data)
        if existing:return _mobile_replay(existing)
        username=str(data.get('username') or '').strip();password=str(data.get('password') or '')
        role = str(data.get('role') or User.ROLE_STAFF).strip().lower()
        if role not in (User.ROLE_ADMIN, User.ROLE_STAFF):raise ValueError('Role must be admin or staff.')
        if not username or len(password)<8:raise ValueError('Username and password (8+ characters) are required.')
        if User.query.filter_by(username=username).first():raise ValueError('Username already exists.')
        u=User(username=username,password_hash=generate_password_hash(password),role=role);db.session.add(u);db.session.flush()
        record_audit(
            "user.create",
            target_type="user",
            target_id=u.id,
            details={"username": u.username, "role": u.role, "source": "api"},
            user=g.api_user,
        )
        return _mobile_finish(op,'create_user',201,{'id':u.id,'username':u.username,'role':u.role,'is_admin':u.is_admin,'is_primary_admin':u.is_primary_admin,'is_active':u.is_active,'created_at':u.created_at.isoformat() if u.created_at else None})
    except ValueError as e:db.session.rollback();return jsonify({'error':str(e)}),400

@api_bp.route("/v1/users/<int:user_id>", methods=("PUT","PATCH"))
@require_api_token
def mobile_update_user(user_id):
    data=request.get_json(silent=True) or {}
    try:
        op,existing=_mobile_operation(data)
        if existing:return _mobile_replay(existing)
        u=User.query.get_or_404(user_id)
        if u.is_system:
            raise PermissionError("System assistant accounts cannot be edited.")
        # Staff (and admins) can always edit their own username/password —
        # that's plain self-service, same as the change-password screen.
        # Editing someone ELSE's account is an admin-only action.
        if u.id != g.api_user.id and not g.api_user.is_admin:
            raise PermissionError('You can only edit your own account.')
        if data.get('username'):
            n=str(data['username']).strip()
            if User.query.filter(User.username==n,User.id!=u.id).first():raise ValueError('Username already exists.')
            u.username=n
        password_changed = bool(data.get('password'))
        if password_changed:
            if len(str(data['password']))<8:raise ValueError('Password must be at least 8 characters.')
            u.password_hash=generate_password_hash(str(data['password']))
            u.biometric_credential_hash = None
            u.api_token = None
            u.api_last_activity_at = None
        was_active = bool(u.is_active)
        if 'is_active' in data and g.api_user.is_admin:
            if u.is_primary_admin and not bool(data['is_active']):
                raise ValueError('The original admin cannot be deactivated.')
            u.is_active = bool(data['is_active'])
            if not u.is_active:
                u.api_token = None
                u.api_last_activity_at = None
        old_role = u.role
        if data.get('role') and g.api_user.is_admin:
            role = str(data['role']).strip().lower()
            if role not in (User.ROLE_ADMIN, User.ROLE_STAFF):raise ValueError('Role must be admin or staff.')
            if u.is_primary_admin and role != User.ROLE_ADMIN:raise ValueError('The original admin cannot be demoted.')
            if u.id == g.api_user.id and role != User.ROLE_ADMIN:
                raise ValueError('You cannot demote your own account.')
            if u.is_admin and role == User.ROLE_STAFF and not g.api_user.is_primary_admin:
                raise PermissionError('Only the original admin can downgrade another admin to staff.')
            u.role=role
        role_changed = old_role != u.role
        deactivated = was_active and not bool(u.is_active)
        if password_changed or role_changed or deactivated:
            # Password, role, and account-state changes invalidate every
            # previously issued device session for the affected account.
            _revoke_user_api_sessions(u.id)
        if role_changed:
            u.api_token = None
            u.api_last_activity_at = None
        record_audit(
            "user.update",
            target_type="user",
            target_id=u.id,
            details={"source": "api", "role_changed": role_changed, "previous_role": old_role, "new_role": u.role},
            user=g.api_user,
        )
        return _mobile_finish(op,'update_user',200,{'id':u.id,'username':u.username,'role':u.role,'is_admin':u.is_admin,'is_primary_admin':u.is_primary_admin,'is_active':u.is_active,'reauth_required':bool(password_changed and u.id == g.api_user.id),'created_at':u.created_at.isoformat() if u.created_at else None})
    except ValueError as e:db.session.rollback();return jsonify({'error':str(e)}),400
    except PermissionError as e:db.session.rollback();return jsonify({'error':str(e)}),403

@api_bp.route("/v1/users/<int:user_id>", methods=("DELETE",))
@require_api_token
@require_admin_api
def mobile_delete_user(user_id):
    u=User.query.get_or_404(user_id)
    if u.is_system:
        return jsonify({'error':'System assistant accounts cannot be removed.'}),403
    if u.is_primary_admin:
        return jsonify({'error':'The original admin account cannot be removed.'}),400
    if u.id==g.api_user.id:
        return jsonify({'error':'You cannot remove your own account.'}),400
    if u.is_admin and not g.api_user.is_primary_admin:
        return jsonify({'error':'Only the original admin can remove another admin account.'}),403
    record_audit(
        "user.delete",
        target_type="user",
        target_id=u.id,
        details={"username": u.username, "role": u.role, "source": "api"},
        user=g.api_user,
    )
    AuditLog.query.filter_by(user_id=u.id).update({"user_id": None}, synchronize_session=False)
    db.session.delete(u)
    db.session.commit()
    return jsonify({'ok':True,'id':user_id})


# ---------------------------------------------------------------------------
# TEAM CHAT
# ---------------------------------------------------------------------------
@api_bp.route("/v1/admin/chat/cleanup", methods=("POST",))
@limiter.limit("5 per minute")
def mobile_admin_chat_cleanup():
    expected = __import__("os").environ.get("CHAT_CLEANUP_SECRET", "").strip()
    provided = request.headers.get("X-Chat-Cleanup-Secret", "").strip()
    if not expected or not provided or not secrets.compare_digest(provided, expected):
        return jsonify({"error": "Unauthorized."}), 401

    cutoff = datetime.utcnow() - timedelta(days=30)
    before_photos = ChatMessage.query.filter(
        ChatMessage.attachment_data.isnot(None),
        ChatMessage.attachment_created_at < cutoff,
    ).count()
    before_audio = ChatMessage.query.filter(
        ChatMessage.audio_data.isnot(None),
        ChatMessage.audio_created_at < cutoff,
    ).count()
    _chat_cleanup_expired_photos()
    return jsonify({
        "ok": True,
        "expired_photos": before_photos,
        "expired_audio": before_audio,
    })


@api_bp.route("/v1/chat/messages", methods=("GET",))
@require_api_token
def mobile_chat_messages():
    # Photo expiry is handled by the protected cleanup endpoint. Chat reads
    # must never depend on the optional cleanup query being healthy.
    limit = min(max(request.args.get("limit", 100, type=int), 1), 200)
    before_id = request.args.get("before_id", type=int)
    account_created_at = g.api_user.created_at
    query = ChatMessage.query
    if account_created_at is not None:
        query = query.filter(ChatMessage.created_at >= account_created_at)
    if before_id:
        query = query.filter(ChatMessage.id < before_id)
    try:
        rows = (
            query
            .options(
                joinedload(ChatMessage.sender),
                joinedload(ChatMessage.edited_by),
                joinedload(ChatMessage.reply_to).joinedload(ChatMessage.sender),
                joinedload(ChatMessage.reply_to).joinedload(ChatMessage.edited_by),
                selectinload(ChatMessage.reactions),
                selectinload(ChatMessage.mentions),
            )
            .order_by(ChatMessage.id.desc())
            .limit(limit)
            .all()
        )
        rows.reverse()
        return jsonify([_chat_message_json(message) for message in rows])
    except Exception as exc:
        db.session.rollback()
        current_app.logger.exception("Team chat GET failed")
        detail = str(exc) if g.api_user.is_admin else "The team chat database is unavailable."
        return jsonify({
            "error": "Team chat is temporarily unavailable.",
            "diagnostic": detail,
        }), 503


@api_bp.route("/v1/chat/unread-summary", methods=("GET",))
@require_api_token
def mobile_chat_unread_summary():
    """Return tiny unread metadata; the launcher must not download message bodies to poll."""
    has_cursor = "after_id" in request.args
    after_id = max(0, request.args.get("after_id", default=0, type=int) or 0)
    account_created_at = g.api_user.created_at

    latest_query = db.session.query(db.func.max(ChatMessage.id))
    if account_created_at is not None:
        latest_query = latest_query.filter(ChatMessage.created_at >= account_created_at)
    latest_id = latest_query.scalar() or 0

    unread_count = 0
    if has_cursor:
        unread_query = ChatMessage.query.filter(
            ChatMessage.id > after_id,
            ChatMessage.sender_user_id != g.api_user.id,
            ChatMessage.deleted_at.is_(None),
        )
        if account_created_at is not None:
            unread_query = unread_query.filter(
                ChatMessage.created_at >= account_created_at,
            )
        unread_count = unread_query.count()
    return jsonify({
        "latest_message_id": int(latest_id),
        "unread_count": int(unread_count),
    })


@api_bp.route("/v1/chat/read-cursors", methods=("GET",))
@require_api_token
def mobile_chat_read_cursors():
    """Return active teammates' last-read cursors for read receipts."""
    rows = (
        db.session.query(ChatReadCursor, User)
        .join(User, User.id == ChatReadCursor.user_id)
        .filter(User.is_active.is_(True), User.is_system.is_(False))
        .all()
    )
    return jsonify([
        {
            "user_id": user.id,
            "username": user.username,
            "last_read_message_id": cursor.last_read_message_id,
            "updated_at": cursor.updated_at.isoformat() if cursor.updated_at else None,
        }
        for cursor, user in rows
    ])


@api_bp.route("/v1/chat/read", methods=("POST",))
@require_api_token
def mobile_mark_chat_read():
    """Advance this account's read cursor without allowing it to move backwards."""
    data = request.get_json(silent=True) or {}
    try:
        message_id = int(data.get("last_read_message_id") or 0)
    except (TypeError, ValueError):
        return jsonify({"error": "A valid last_read_message_id is required."}), 400
    if message_id < 1:
        return jsonify({"error": "A valid last_read_message_id is required."}), 400
    message = ChatMessage.query.get(message_id)
    if message is None:
        return jsonify({"error": "Chat message not found."}), 404
    if (
        g.api_user.created_at is not None
        and message.created_at < g.api_user.created_at
    ):
        return jsonify({"error": "This message predates your account."}), 403

    cursor = ChatReadCursor.query.filter_by(user_id=g.api_user.id).first()
    if cursor is None:
        cursor = ChatReadCursor(
            user_id=g.api_user.id,
            last_read_message_id=message_id,
            updated_at=datetime.utcnow(),
        )
        db.session.add(cursor)
    elif (
        cursor.last_read_message_id is None
        or message_id > cursor.last_read_message_id
    ):
        cursor.last_read_message_id = message_id
        cursor.updated_at = datetime.utcnow()
    db.session.commit()
    return jsonify({
        "last_read_message_id": cursor.last_read_message_id,
        "updated_at": cursor.updated_at.isoformat() if cursor.updated_at else None,
    })


@api_bp.route("/v1/chat/messages/<int:message_id>", methods=("GET",))
@require_api_token
def mobile_chat_message(message_id):
    message = ChatMessage.query.get_or_404(message_id)
    if (
        g.api_user.created_at is not None
        and message.created_at < g.api_user.created_at
    ):
        return jsonify({"error": "This message predates your account."}), 403
    return jsonify(_chat_message_json(message))


@api_bp.route("/v1/chat/diagnostic", methods=("GET",))
@require_api_token
def mobile_chat_diagnostic():
    if not g.api_user.is_admin:
        return jsonify({"error": "Administrator access required."}), 403

    inspector = sa_inspect(db.engine)
    required = {
        "chat_messages": [
            "id", "sender_user_id", "content", "original_content", "edited_at",
            "edited_by_user_id", "deleted_at", "deleted_by_user_id",
            "attachment_data", "attachment_mimetype", "attachment_filename",
            "attachment_created_at", "audio_data", "audio_mimetype", "audio_filename",
            "audio_created_at", "client_operation_id", "reply_to_id", "created_at",
        ],
        "chat_reactions": ["id", "message_id", "user_id", "emoji", "created_at"],
        "chat_mentions": ["id", "message_id", "user_id", "created_at"],
    }
    schema = {}
    for table, columns in required.items():
        exists = inspector.has_table(table)
        present = set()
        if exists:
            present = {column["name"] for column in inspector.get_columns(table)}
        schema[table] = {
            "exists": exists,
            "missing_columns": [column for column in columns if column not in present],
        }

    # Inspector calls above use independent connections. Clear any failed
    # request-scoped ORM transaction before reading Alembic metadata; PostgreSQL
    # rejects every statement after a transaction error until rollback.
    db.session.rollback()
    alembic_versions = []
    try:
        alembic_versions = [
            str(row[0])
            for row in db.session.execute(
                sa_text("SELECT version_num FROM alembic_version ORDER BY version_num")
            ).all()
        ]
    except Exception as exc:
        db.session.rollback()
        alembic_versions = [f"ERROR: {exc}"]

    return jsonify({
        "ok": all(item["exists"] and not item["missing_columns"] for item in schema.values()),
        "alembic_versions": alembic_versions,
        "schema": schema,
    })


@api_bp.route("/v1/chat/messages", methods=("POST",))
@limiter.limit("30 per minute")
@require_api_token
def mobile_create_chat_message():
    # Photo expiry is handled separately so a cleanup/schema problem cannot
    # make ordinary chat sends fail.
    data = request.get_json(silent=True) or {}
    content = str(data.get("content") or "").strip()
    attachment_b64 = str(data.get("attachment_base64") or "").strip()
    audio_b64 = str(data.get("audio_base64") or "").strip()
    client_operation_id = str(data.get("client_operation_id") or "").strip()[:100] or None
    if client_operation_id:
        existing = ChatMessage.query.filter_by(
            client_operation_id=client_operation_id,
            sender_user_id=g.api_user.id,
        ).first()
        if existing is not None:
            return jsonify(_chat_message_json(existing)), 200
    if not content and not attachment_b64 and not audio_b64:
        return jsonify({"error": "Message cannot be empty."}), 400
    if len(content) > 4000:
        return jsonify({"error": "Message is too long. Maximum is 4000 characters."}), 400

    reply_to_id = data.get("reply_to_id")
    try:
        reply_to_id = int(reply_to_id) if reply_to_id not in (None, "", 0, "0") else None
    except (TypeError, ValueError):
        return jsonify({"error": "Invalid reply message."}), 400

    try:
        reply_to = None
        if reply_to_id is not None:
            reply_to = ChatMessage.query.get(reply_to_id)
            if (
                reply_to is None
                or (
                    g.api_user.created_at is not None
                    and reply_to.created_at < g.api_user.created_at
                )
            ):
                raise ValueError("You cannot reply to a message from before your account was created.")

        attachment = None
        attachment_mimetype = None
        attachment_filename = None
        audio = None
        audio_mimetype = None
        audio_filename = None
        if audio_b64 and attachment_b64:
            raise ValueError("A message can contain a photo or a voice recording, not both.")
        if audio_b64:
            try:
                audio = base64.b64decode(audio_b64, validate=True)
            except Exception:
                raise ValueError("Invalid audio data.")
            if len(audio) > 8 * 1024 * 1024:
                raise ValueError("Voice recording is too large. Maximum upload is 8 MB.")
            requested_mimetype = str(data.get("audio_mimetype") or "audio/wav").lower().strip()
            allowed_audio = {
                "audio/wav", "audio/x-wav", "audio/wave",
                "audio/webm", "audio/ogg", "audio/mp4", "audio/m4a",
                "audio/aac", "audio/mpeg",
            }
            if requested_mimetype not in allowed_audio:
                raise ValueError("Unsupported voice recording format.")
            audio_mimetype = requested_mimetype
            safe_name = secure_filename(str(data.get("audio_filename") or "voice-message.wav"))[:180] or "voice-message.wav"
            audio_filename = safe_name
            if audio_mimetype in {"audio/x-wav", "audio/wave"}:
                audio_mimetype = "audio/wav"
        if attachment_b64:
            try:
                raw = base64.b64decode(attachment_b64, validate=True)
            except Exception:
                raise ValueError("Invalid photo data.")
            if len(raw) > 12 * 1024 * 1024:
                raise ValueError("Photo is too large. Maximum upload is 12 MB.")
            try:
                from PIL import Image
                image = Image.open(io.BytesIO(raw))
                image = image.convert("RGB")
                image.thumbnail((1600, 1600), Image.Resampling.LANCZOS)
                out = io.BytesIO()
                image.save(out, format="JPEG", quality=78, optimize=True)
                attachment = out.getvalue()
                attachment_mimetype = "image/jpeg"
                safe_name = secure_filename(str(data.get("attachment_filename") or "photo"))[:180] or "photo"
                attachment_filename = safe_name.rsplit(".", 1)[0] + ".jpg"
                if len(attachment) > 2 * 1024 * 1024:
                    out = io.BytesIO()
                    image.save(out, format="JPEG", quality=62, optimize=True)
                    attachment = out.getvalue()
            except Exception:
                raise ValueError("The uploaded file is not a valid image.")

        message = ChatMessage(
            sender_user_id=g.api_user.id,
            content=content or "",
            original_content=None,
            reply_to_id=reply_to_id,
            attachment_data=attachment,
            attachment_mimetype=attachment_mimetype,
            attachment_filename=attachment_filename,
            attachment_created_at=datetime.utcnow() if attachment else None,
            audio_data=audio,
            audio_mimetype=audio_mimetype,
            audio_filename=audio_filename,
            audio_created_at=datetime.utcnow() if audio else None,
            client_operation_id=client_operation_id,
        )
        db.session.add(message)
        db.session.flush()

        active_users = User.query.filter(User.is_active.is_(True)).all()
        users_by_name = {user.username.casefold(): user for user in active_users if user.username}
        mentioned_ids = set()
        for match in re.finditer(r"(?<![A-Za-z0-9_])@([A-Za-z0-9_.-]{1,50})", content):
            mentioned = users_by_name.get(match.group(1).casefold())
            if mentioned is None or mentioned.id == g.api_user.id or mentioned.id in mentioned_ids:
                continue
            mentioned_ids.add(mentioned.id)
            db.session.add(ChatMention(message_id=message.id, user_id=mentioned.id))

        if re.search(r"(?<![A-Za-z0-9_])@annie\b", content, re.IGNORECASE):
            annie_user = User.query.filter_by(is_system=True).first()
            if annie_user and annie_user.id not in mentioned_ids:
                mentioned_ids.add(annie_user.id)
                db.session.add(ChatMention(message_id=message.id, user_id=annie_user.id))

        db.session.flush()
        special_user_ids = set(mentioned_ids)
        if reply_to is not None and reply_to.sender_user_id != g.api_user.id:
            special_user_ids.add(reply_to.sender_user_id)
        record_audit(
            "chat.message",
            target_type="chat_message",
            target_id=message.id,
            details={
                "reply_to_id": reply_to_id,
                "mention_user_ids": sorted(mentioned_ids),
                "has_photo": bool(attachment),
                "has_audio": bool(audio),
            },
            user=g.api_user,
        )

        # Queue the push in the SAME transaction as the chat message. The
        # outbox must never depend on a daemon thread that can disappear when
        # the request worker is recycled or the Render instance sleeps.
        queue_chat_message_notifications(
            message,
            special_user_ids=special_user_ids,
        )
        _schedule_outbox_flush()

        server_annie_requested = (
            re.search(r"(?<![A-Za-z0-9_])@annie\b", content, re.IGNORECASE)
            and data.get("local_annie") is not True
        )
        if server_annie_requested:
            db.session.add(
                AnnieReplyTask(
                    message_id=message.id,
                    asker_user_id=g.api_user.id,
                    status="pending",
                )
            )

        # The chat message, push outbox entries, and optional durable Annie
        # task commit together. Reply generation runs after the response path
        # is no longer holding the request's database transaction.
        db.session.commit()

        if server_annie_requested:
            try:
                from app.services.annie import schedule_annie_reply_processing
                schedule_annie_reply_processing(current_app._get_current_object())
            except Exception:
                current_app.logger.exception(
                    "Could not schedule Annie reply task for chat message %s",
                    message.id,
                )
        return jsonify(_chat_message_json(message)), 201
    except ValueError as exc:
        db.session.rollback()
        return jsonify({"error": str(exc)}), 400
    except Exception as exc:
        db.session.rollback()
        current_app.logger.exception("Team chat POST failed")
        detail = str(exc) if g.api_user.is_admin else "The team chat database is unavailable."
        return jsonify({
            "error": "Team chat message could not be saved.",
            "diagnostic": detail,
        }), 503



@api_bp.route("/v1/annie/context", methods=("POST",))
@limiter.limit("20 per minute")
@require_api_token
def mobile_annie_context():
    """Return only the authenticated user's permission-filtered Oma snapshot."""
    data = request.get_json(silent=True)
    if not isinstance(data, dict):
        return jsonify({"error": "Invalid request body."}), 400
    question = str(data.get("question") or "").strip()
    if not question:
        return jsonify({"error": "Ask Annie a question first."}), 400
    if len(question) > 1000:
        return jsonify({"error": "Annie questions are limited to 1,000 characters."}), 400

    from app.services.annie import build_business_context
    context = build_business_context(g.api_user, question)
    return jsonify({"assistant": "Annie", "user_id": g.api_user.id, "context": context, "read_only": True})



@api_bp.route("/v1/annie/fallback", methods=("POST",))
@limiter.limit("10 per minute")
@require_api_token
def mobile_annie_fallback():
    """Use the existing database-backed Annie answer if local inference is unavailable."""
    data = request.get_json(silent=True)
    if not isinstance(data, dict):
        return jsonify({"error": "Invalid request body."}), 400
    try:
        question_message_id = int(data.get("question_message_id"))
    except (TypeError, ValueError):
        return jsonify({"error": "A valid question message is required."}), 400

    source = db.session.get(ChatMessage, question_message_id)
    if (
        source is None or source.deleted_at is not None
        or source.sender_user_id != g.api_user.id or not source.content
    ):
        return jsonify({"error": "The original Annie question is unavailable."}), 404

    from app.services.annie import is_annie_mention, process_annie_question
    if not is_annie_mention(source.content):
        return jsonify({"error": "The selected message does not mention Annie."}), 400

    try:
        reply = process_annie_question(source.id, g.api_user.id)
        if reply is None:
            return jsonify({"error": "Annie could not answer this message."}), 409
        return jsonify(_chat_message_json(reply))
    except Exception:
        db.session.rollback()
        current_app.logger.exception(
            "Database-backed Annie fallback failed for message %s",
            source.id,
        )
        return jsonify({"error": "Annie's fallback answer could not be created."}), 503


@api_bp.route("/v1/annie/local-reply", methods=("POST",))
@limiter.limit("10 per minute")
@require_api_token
def mobile_annie_local_reply():
    """Persist an on-device-generated Annie answer against its original question."""
    data = request.get_json(silent=True)
    if not isinstance(data, dict):
        return jsonify({"error": "Invalid request body."}), 400
    try:
        question_message_id = int(data.get("question_message_id"))
    except (TypeError, ValueError):
        return jsonify({"error": "A valid question message is required."}), 400

    content = str(data.get("content") or "").strip()
    if not content:
        return jsonify({"error": "Annie's answer cannot be empty."}), 400
    if len(content) > 4000:
        return jsonify({"error": "Annie's answer is too long."}), 400

    source = db.session.get(ChatMessage, question_message_id)
    if (
        source is None or source.deleted_at is not None
        or source.sender_user_id != g.api_user.id or not source.content
    ):
        return jsonify({"error": "The original Annie question is unavailable."}), 404

    from app.services.annie import _active_staff_ids, is_annie_mention, post_annie_message
    if not is_annie_mention(source.content):
        return jsonify({"error": "The selected message does not mention Annie."}), 400
    if (
        g.api_user.created_at is not None and source.created_at is not None
        and source.created_at < g.api_user.created_at
    ):
        return jsonify({"error": "You cannot ask Annie about conversations from before your account was created."}), 403

    event_key = f"annie-reply-{source.id}"
    try:
        reply, created = post_annie_message(
            content, event_key=event_key, recipient_user_ids=[],
            push_type="chat_message",
            push_data={"reply_to_id": str(source.id), "source": "on_device_ai"},
        )
        if created:
            db.session.commit()
            try:
                bot = User.query.filter_by(is_system=True).first()
                preview = " ".join(reply.content.split())
                if len(preview) > 180:
                    preview = preview[:177].rstrip() + "..."
                for user_id in _active_staff_ids():
                    if not PushDevice.query.filter_by(user_id=user_id, enabled=True).first():
                        continue
                    queue_user_notification(
                        user_id, event_type="chat_message", title="Annie",
                        body=preview,
                        data={
                            "type": "chat_message",
                            "chat_message_id": str(reply.id),
                            "sender_user_id": str(bot.id if bot else ""),
                            "sender_username": "Annie",
                            "message_content": preview,
                            "sound": "chat_message",
                            "reply_to_id": str(source.id),
                        },
                    )
                db.session.commit()
                _schedule_outbox_flush()
            except Exception:
                db.session.rollback()
                current_app.logger.exception(
                    "Local Annie answer %s was saved, but push delivery could not be queued",
                    reply.id,
                )
        return jsonify(_chat_message_json(reply)), 201 if created else 200
    except Exception:
        db.session.rollback()
        current_app.logger.exception("Could not save local Annie answer for message %s", source.id)
        return jsonify({"error": "Annie's answer could not be saved. Please try again."}), 503


@api_bp.route("/v1/chat/messages/<int:message_id>", methods=("PUT", "PATCH", "DELETE"))
@limiter.limit("60 per minute")
@require_api_token
def mobile_modify_chat_message(message_id):
    message = ChatMessage.query.get_or_404(message_id)
    if message.sender is not None and getattr(message.sender, "is_system", False):
        return jsonify({"error": "Annie's assistant messages cannot be edited or deleted."}), 403
    if g.api_user.created_at and message.created_at < g.api_user.created_at:
        return jsonify({"error": "This message predates your account."}), 403

    if request.method == "DELETE":
        if not g.api_user.is_admin and message.sender_user_id != g.api_user.id:
            return jsonify({"error": "You can only delete your own messages."}), 403
        if message.deleted_at is not None:
            return jsonify(_chat_message_json(message))
        message.deleted_at = datetime.utcnow()
        message.deleted_by_user_id = g.api_user.id
        record_audit(
            "chat.message.delete",
            target_type="chat_message",
            target_id=message.id,
            details={"sender_user_id": message.sender_user_id},
            user=g.api_user,
        )
        db.session.commit()
        return jsonify(_chat_message_json(message))

    data = request.get_json(silent=True) or {}
    if message.deleted_at is not None:
        return jsonify({"error": "Deleted messages cannot be edited."}), 400
    if not g.api_user.is_admin and message.sender_user_id != g.api_user.id:
        return jsonify({"error": "You can only edit your own messages."}), 403
    content = str(data.get("content") or "").strip()
    if not content and not message.attachment_data:
        return jsonify({"error": "Message cannot be empty."}), 400
    if len(content) > 4000:
        return jsonify({"error": "Message is too long. Maximum is 4000 characters."}), 400

    if message.original_content is None:
        message.original_content = message.content
    message.content = content
    message.edited_at = datetime.utcnow()
    message.edited_by_user_id = g.api_user.id
    record_audit(
        "chat.message.edit",
        target_type="chat_message",
        target_id=message.id,
        details={"sender_user_id": message.sender_user_id},
        user=g.api_user,
    )
    db.session.commit()
    return jsonify(_chat_message_json(message))


@api_bp.route("/v1/chat/messages/<int:message_id>/react", methods=("POST", "DELETE"))
@limiter.limit("120 per minute")
@require_api_token
def mobile_react_chat_message(message_id):
    message = ChatMessage.query.get_or_404(message_id)
    if g.api_user.created_at and message.created_at < g.api_user.created_at:
        return jsonify({"error": "This message predates your account."}), 403
    data = request.get_json(silent=True) or {}
    emoji = str(data.get("emoji") or "").strip()
    if not emoji or len(emoji) > 32:
        return jsonify({"error": "Choose a valid emoji reaction."}), 400
    if message.deleted_at is not None and not g.api_user.is_admin:
        return jsonify({"error": "Deleted messages cannot receive reactions."}), 400

    reaction = ChatReaction.query.filter_by(
        message_id=message.id, user_id=g.api_user.id, emoji=emoji
    ).first()
    if request.method == "DELETE":
        if reaction:
            db.session.delete(reaction)
    elif reaction:
        db.session.delete(reaction)
    else:
        reaction = ChatReaction(
            message_id=message.id,
            user_id=g.api_user.id,
            emoji=emoji,
        )
        db.session.add(reaction)
        # The notification is part of the same transaction as the reaction.
        # Never notify the message author about their own reaction.
        if message.sender_user_id != g.api_user.id:
            message._reaction_emoji = emoji
            queue_chat_reaction_notification(
                message,
                actor_user_id=g.api_user.id,
            )
    db.session.commit()
    if request.method == "POST" and reaction is not None:
        _schedule_outbox_flush()
    return jsonify(_chat_message_json(message))


@api_bp.route("/v1/chat/messages/<int:message_id>/audio-token", methods=("GET",))
@require_api_token
def mobile_chat_audio_token(message_id):
    message = ChatMessage.query.get_or_404(message_id)
    if g.api_user.created_at and message.created_at < g.api_user.created_at:
        return jsonify({"error": "This message predates your account."}), 403
    if not message.audio_data:
        return jsonify({"error": "This voice recording has expired or no longer exists."}), 404
    serializer = URLSafeTimedSerializer(
        current_app.secret_key,
        salt="oma-chat-audio",
    )
    media_token = serializer.dumps({
        "user_id": g.api_user.id,
        "message_id": message.id,
    })
    return jsonify({
        "url": f"/api/v1/chat/messages/{message.id}/audio?media_token={media_token}",
        "expires_in": 300,
    })


@api_bp.route("/v1/chat/messages/<int:message_id>/audio", methods=("GET",))
def mobile_chat_audio(message_id):
    message = ChatMessage.query.get_or_404(message_id)
    user = getattr(g, "api_user", None)

    if user is None:
        token = (request.args.get("media_token") or "").strip()
        if not token:
            return jsonify({"error": "Authentication required."}), 401
        try:
            serializer = URLSafeTimedSerializer(
                current_app.secret_key,
                salt="oma-chat-audio",
            )
            payload = serializer.loads(token, max_age=300)
        except (BadSignature, SignatureExpired):
            return jsonify({"error": "This audio link has expired."}), 401
        if not isinstance(payload, dict):
            return jsonify({"error": "This audio link is invalid."}), 401
        try:
            token_message_id = int(payload.get("message_id") or 0)
            token_user_id = int(payload.get("user_id") or 0)
        except (TypeError, ValueError, OverflowError):
            return jsonify({"error": "This audio link is invalid."}), 401
        if token_message_id != message.id or token_user_id <= 0 or token_user_id > 2147483647:
            return jsonify({"error": "This audio link is invalid."}), 401
        user = User.query.get(token_user_id)
        if user is None or not user.is_active:
            return jsonify({"error": "This audio link is no longer valid."}), 401

    if user.created_at and message.created_at < user.created_at:
        return jsonify({"error": "This message predates your account."}), 403
    if not message.audio_data:
        return jsonify({"error": "This voice recording has expired or no longer exists."}), 404
    from flask import Response
    response = Response(message.audio_data, mimetype=message.audio_mimetype or "audio/wav")
    response.headers["Content-Disposition"] = f'inline; filename="{message.audio_filename or "voice-message.wav"}"'
    response.headers["Cache-Control"] = "private, no-store"
    response.headers["Pragma"] = "no-cache"
    return response


@api_bp.route("/v1/chat/messages/<int:message_id>/attachment", methods=("GET",))
@require_api_token
def mobile_chat_attachment(message_id):
    message = ChatMessage.query.get_or_404(message_id)
    if g.api_user.created_at and message.created_at < g.api_user.created_at:
        return jsonify({"error": "This message predates your account."}), 403
    if not message.attachment_data:
        return jsonify({"error": "This photo has expired or no longer exists."}), 404
    from flask import Response
    response = Response(message.attachment_data, mimetype=message.attachment_mimetype or "image/jpeg")
    response.headers["Content-Disposition"] = f'attachment; filename="{message.attachment_filename or "photo.jpg"}"'
    response.headers["Cache-Control"] = "private, no-store"
    response.headers["Pragma"] = "no-cache"
    return response


@api_bp.route("/v1/admin/sales/<int:sale_id>", methods=("DELETE",))
@require_api_token
@require_admin_api
def mobile_delete_sale(sale_id):
    sale = Sale.query.get_or_404(sale_id)
    if sale.delivery_id:
        return jsonify({"error": "Remove the sale from its delivery before deleting it."}), 400
    if sale.batch_id is not None:
        return jsonify({"error": "This sale belongs to a departed shipment batch. Its manifest is locked and the sale cannot be deleted."}), 400
    if sale.payments:
        return jsonify({"error": "A sale with recorded payments cannot be deleted; its payment ledger must be preserved."}), 400
    if sale.shipping_payment_settled:
        return jsonify({"error": "A sale with settled shipping cannot be deleted."}), 400

    try:
        if sale.is_stock_sale and sale.order_status != "Cancelled":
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
                        db.session.delete(consumption)
                    product.stock += item.qty
                    db.session.add(
                        StockLog(
                            product_id=product.id,
                            change_qty=item.qty,
                            reason=f"Deleted sale #{sale.id}",
                        )
                    )
        else:
            # A cancelled sale already returned its stock. Remove only the
            # consumption audit rows so the sale can be deleted without a
            # second inventory restoration.
            for item in sale.items:
                for consumption in InventoryLotConsumption.query.filter_by(sale_item_id=item.id).all():
                    db.session.delete(consumption)
        from app.services.profit_allocations import reverse_sale_allocation
        reverse_sale_allocation(sale, "deleted")
        record_audit(
            "sale.delete",
            target_type="sale",
            target_id=sale.id,
            details={"order_id": sale.order_id, "sale_type": sale.sale_type},
            user=g.api_user,
        )
        db.session.delete(sale)
        db.session.commit()
        return jsonify({"ok": True, "id": sale_id})
    except Exception:
        db.session.rollback()
        raise


@api_bp.route("/v1/admin/batches/<int:batch_id>", methods=("DELETE",))
@require_api_token
@require_admin_api
def mobile_delete_batch(batch_id):
    batch = ShipmentBatch.query.get_or_404(batch_id)
    if batch.status != ShipmentBatch.STATUS_IN_TRANSIT:
        return jsonify({"error": "Only an In Transit shipment batch can be deleted. Undo its arrival first."}), 400
    if batch.sales or batch.stock_purchases:
        return jsonify({"error": "This departed batch has a locked stock and preorder manifest and cannot be deleted."}), 400
    sale_ids = []
    record_audit(
        "batch.delete",
        target_type="shipment_batch",
        target_id=batch.id,
        details={"name": batch.name, "sale_ids": sale_ids},
        user=g.api_user,
    )
    db.session.delete(batch)
    db.session.commit()
    return jsonify({"ok": True, "id": batch_id, "detached_sale_ids": sale_ids})



# ---------------------------------------------------------------------------
# PROFIT ALLOCATION — owner/admin-only period accounting and disbursement.
# ---------------------------------------------------------------------------
def _profit_period_payload(period):
    from app.services.profit_allocations import period_summary
    return period_summary(period)


@api_bp.route("/v1/admin/profit-allocations/<period_key>", methods=("GET",))
@require_api_token
@require_admin_api
def mobile_profit_allocations(period_key):
    from app.services.profit_allocations import ProfitAllocationError, _period_dates
    from app.models import ProfitAllocationPeriod
    try:
        start, end = _period_dates(period_key)
    except ProfitAllocationError as exc:
        return jsonify({"error": str(exc)}), 400
    period = ProfitAllocationPeriod.query.filter_by(period_key=period_key).first()
    if period is None:
        return jsonify({
            "period": period_key, "start_date": start.isoformat(), "end_date": end.isoformat(),
            "status": "not_generated", "is_disbursed": False,
            "totals": {"eligible_profit": 0, "owner_salary": 0, "business_growth": 0, "tax_emergency": 0},
            "allocations": [], "adjustments": [], "disbursements": {},
            "awaiting_dispense": {"owner_salary": 0, "business_growth": 0, "tax_emergency": 0},
            "outstanding": {"owner_salary": 0, "business_growth": 0, "tax_emergency": 0},
        })
    return jsonify(_profit_period_payload(period))


@api_bp.route("/v1/admin/profit-allocations/<period_key>/generate", methods=("POST",))
@require_api_token
@require_admin_api
def mobile_generate_profit_allocations(period_key):
    from app.services.profit_allocations import ProfitAllocationError, prepare_period
    try:
        period = prepare_period(period_key)
        record_audit(
            "profit_allocations.generate", target_type="profit_allocation_period",
            target_id=period.period_key,
            details={"period": period.period_key, "allocation_count": len(period.allocations)},
            user=g.api_user,
        )
        db.session.commit()
        return jsonify(_profit_period_payload(period))
    except ProfitAllocationError as exc:
        db.session.rollback()
        return jsonify({"error": str(exc)}), 400
    except Exception:
        db.session.rollback()
        raise


@api_bp.route("/v1/admin/profit-allocations/<period_key>/disburse", methods=("POST",))
@require_api_token
@require_admin_api
def mobile_disburse_profit_allocations(period_key):
    from app.services.profit_allocations import ProfitAllocationError, record_period_disbursement
    data = request.get_json(silent=True) or {}
    try:
        period = record_period_disbursement(period_key, data.get("bucket"), data, g.api_user)
        record_audit(
            "profit_allocations.sent_to_accounts", target_type="profit_allocation_period",
            target_id=period.period_key,
            details={"period": period.period_key, "bucket": data.get("bucket"), "amount": str(data.get("amount")), "reference": data.get("reference")},
            user=g.api_user,
        )
        db.session.commit()
        return jsonify(_profit_period_payload(period))
    except ProfitAllocationError as exc:
        db.session.rollback()
        return jsonify({"error": str(exc)}), 400
    except Exception:
        db.session.rollback()
        raise


@api_bp.route("/v1/admin/profit-allocations/<period_key>/dispense", methods=("POST",))
@require_api_token
@require_admin_api
def mobile_confirm_profit_allocation_dispensed(period_key):
    from app.services.profit_allocations import ProfitAllocationError, confirm_period_bucket_dispensed
    data = request.get_json(silent=True) or {}
    try:
        period = confirm_period_bucket_dispensed(period_key, data.get("bucket"), g.api_user)
        record_audit(
            "profit_allocations.dispense", target_type="profit_allocation_period",
            target_id=period.period_key,
            details={"period": period.period_key, "bucket": data.get("bucket")},
            user=g.api_user,
        )
        db.session.commit()
        return jsonify(_profit_period_payload(period))
    except ProfitAllocationError as exc:
        db.session.rollback()
        return jsonify({"error": str(exc)}), 400
    except Exception:
        db.session.rollback()
        raise


@api_bp.route("/v1/reports/sales", methods=("GET",))
@require_api_token
def mobile_sales_report():
    from datetime import timedelta
    def parse(v):
        try:return date.fromisoformat(v) if v else None
        except ValueError:return None
    end=parse(request.args.get('end_date')) or date.today();start=parse(request.args.get('start_date')) or end-timedelta(days=29)
    sales=_sale_query_with_details().filter(Sale.sale_date>=start,Sale.sale_date<=end).order_by(Sale.sale_date.desc(),Sale.id.desc()).all()
    totals = {
        'subtotal': sum((s.subtotal_amount or 0) for s in sales),
        'estimated_shipping': sum((s.estimated_shipping_cost or 0) for s in sales),
        'actual_shipping': sum((s.actual_shipping_cost or 0) for s in sales),
        'total': sum((s.total_amount or 0) for s in sales),
    }
    if g.api_user.is_admin:
        from app.services.reports import sales_profit_totals
        totals.update(sales_profit_totals(sales))
    return jsonify({
        'start_date': start.isoformat(),
        'end_date': end.isoformat(),
        'totals': {k: float(v) for k, v in totals.items()},
        'sales': [_sale_json(s) for s in sales],
    })

@api_bp.route("/v1/reports/shipping", methods=("GET",))
@require_api_token
def mobile_shipping_report():
    return jsonify([{'sale_id':s.id,'customer_name':s.customer_name,'batch_name':s.batch.name if s.batch else '','batch_status':s.batch.status if s.batch else '','estimated_shipping_cost':float(s.estimated_shipping_cost or 0),'actual_shipping_cost':float(s.actual_shipping_cost or 0),'shipping_payment_settled':bool(s.shipping_payment_settled)} for s in Sale.query.filter(Sale.batch_id.isnot(None)).order_by(Sale.id).all()])

@api_bp.route("/v1/reports/inventory", methods=("GET",))
@require_api_token
def mobile_inventory_report():return jsonify([_product_json(x) for x in Product.query.order_by(Product.name).all()])

@api_bp.route("/v1/admin/clear-test-data", methods=("POST",))
@require_api_token
@require_admin_api
def mobile_clear_test_data():
    from app.services.data_tools import clear_test_data, CONFIRMATION_PHRASE
    data=request.get_json(silent=True) or {}
    if data.get('confirmation')!=CONFIRMATION_PHRASE:return jsonify({'error':f'Type exactly: {CONFIRMATION_PHRASE}'}),400
    try:
        counts=clear_test_data(data.get('confirmation'))
    except ValueError as e:
        return jsonify({'error':str(e)}),400
    return jsonify({'ok':True,'counts':counts})

# ---------------------------------------------------------------------------
# PRIVATE ANNIE — owner-only executive assistant conversation.
# ---------------------------------------------------------------------------
def _require_primary_annie_admin():
    if not g.api_user.is_primary_admin:
        return jsonify({"error": "This private assistant is available only to the primary admin."}), 403
    return None


def _private_annie_message_json(row):
    return {
        "id": row.id,
        "sender": row.sender_role,
        "content": row.content,
        "is_team_draft": bool(row.is_team_draft),
        "team_message_id": row.team_message_id,
        "created_at": row.created_at.isoformat() if row.created_at else None,
    }


@api_bp.route("/v1/annie/private-chat", methods=("GET",))
@require_api_token
def mobile_annie_private_chat():
    denied = _require_primary_annie_admin()
    if denied:
        return denied
    rows = AnniePrivateMessage.query.filter_by(
        primary_admin_id=g.api_user.id
    ).order_by(AnniePrivateMessage.created_at.asc(), AnniePrivateMessage.id.asc()).limit(200).all()
    return jsonify([_private_annie_message_json(row) for row in rows])


@api_bp.route("/v1/annie/private-chat", methods=("POST",))
@require_api_token
def mobile_annie_private_chat_send():
    denied = _require_primary_annie_admin()
    if denied:
        return denied
    data = request.get_json(silent=True) or {}
    prompt = str(data.get("content") or "").strip()
    if not prompt:
        return jsonify({"error": "Write a message for Annie first."}), 400
    if len(prompt) > 4000:
        return jsonify({"error": "Message is too long. Keep it under 4,000 characters."}), 400

    admin_message = AnniePrivateMessage(
        primary_admin_id=g.api_user.id, sender_role="admin", content=prompt,
    )
    db.session.add(admin_message)

    memo_match = re.match(
        r"^(?:please\s+)?(?:tell|inform|announce to|send to)\s+(?:the\s+)?team\b\s*[:,—-]?\s*(.+)$",
        prompt, flags=re.IGNORECASE | re.DOTALL,
    )
    is_draft = bool(memo_match)
    if is_draft:
        instruction = re.sub(r"^that\s+", "", memo_match.group(1).strip(), flags=re.IGNORECASE)
        if instruction:
            instruction = instruction[0].upper() + instruction[1:]
        if instruction and instruction[-1] not in ".!?":
            instruction += "."
        draft = (
            "TEAM MEMO\n\nDear Team,\n\n"
            + instruction
            + "\n\nPlease take note and act accordingly. "
              "If anything is unclear, kindly seek clarification through the team chat.\n\n"
              "Thank you,\nOma Management"
        )
        answer = (
            "I've prepared a team memo for your review. It has not been sent. "
            "Use Send to Team when you're happy with the wording.\n\n" + draft
        )
    else:
        from app.services.annie import answer_question
        answer = answer_question(g.api_user, prompt)
        if not answer:
            answer = "I'm here. I can look up Oma records, prepare team memos, and help organise your next actions."

    assistant_message = AnniePrivateMessage(
        primary_admin_id=g.api_user.id,
        sender_role="annie",
        content=answer,
        is_team_draft=is_draft,
    )
    db.session.add(assistant_message)
    db.session.commit()
    return jsonify({
        "admin_message": _private_annie_message_json(admin_message),
        "assistant_message": _private_annie_message_json(assistant_message),
    }), 201


@api_bp.route("/v1/annie/private-chat/send-to-team", methods=("POST",))
@require_api_token
def mobile_annie_private_chat_send_to_team():
    denied = _require_primary_annie_admin()
    if denied:
        return denied
    data = request.get_json(silent=True) or {}
    content = str(data.get("content") or "").strip()
    if not content or len(content) > 4000:
        return jsonify({"error": "A valid team memo is required."}), 400
    from app.services.annie import post_annie_message
    try:
        team_message, created = post_annie_message(
            content,
            event_key="annie-owner-memo-" + secrets.token_hex(16),
            push_type="chat_message",
        )
        private_ack = AnniePrivateMessage(
            primary_admin_id=g.api_user.id,
            sender_role="annie",
            content="Sent to the Oma team chat.",
            is_team_draft=False,
            team_message_id=team_message.id,
        )
        db.session.add(private_ack)
        db.session.commit()
        _schedule_outbox_flush()
        return jsonify({
            "sent": True,
            "team_message_id": team_message.id,
            "private_message": _private_annie_message_json(private_ack),
        }), 201
    except Exception:
        db.session.rollback()
        current_app.logger.exception("Primary admin Annie memo delivery failed")
        return jsonify({"error": "Annie could not send the memo. Your draft is still available; please try again."}), 503


# ---------------------------------------------------------------------------
# PHASE 1 — PROGRESSIVE STOCK PURCHASE AND INVENTORY COSTING API
from app.models import (
    StockPurchase, StockPurchaseItem, StockPurchasePayment, StockPurchaseExpense,
    StockReceipt, InventoryLot, InventoryLotConsumption, InventoryLotAdjustment,
)
from app.services.stock_costing import (
    create_stock_purchase, add_stock_purchase_item, update_stock_purchase,
    update_stock_purchase_item, delete_stock_purchase, record_stock_payment,
    record_stock_expense, receive_stock, mark_stock_sale_ready,
    stock_purchase_json, inventory_lots_json, StockCostingError,
    refresh_product_inventory_cost,
)


def _stock_operation(data):
    operation_id = str((data or {}).get("operation_id") or "").strip()
    if not operation_id:
        raise StockCostingError("operation_id is required for safe stock-record updates.")
    try:
        return _mobile_operation(data)
    except ValueError as exc:
        raise StockCostingError(str(exc))


def _require_stock_shipping_method(item):
    if not isinstance(item, dict):
        raise StockCostingError("Each stock item must be a valid product entry.")
    method = str(item.get("shipping_method") or "").strip().lower()
    if method not in {"sea", "normal", "express", "normal_air", "express_air", "air"}:
        raise StockCostingError("Choose a shipping method: Sea, Normal Air or Express Air for every new stock item.")


@api_bp.route("/v1/stock-purchases", methods=("GET", "POST"))
@require_api_token
def mobile_stock_purchases():
    if request.method == "GET":
        status = (request.args.get("status") or "").strip()
        query = StockPurchase.query.order_by(StockPurchase.updated_at.desc())
        if status:
            query = query.filter_by(status=status)
        return jsonify({"purchases": [stock_purchase_json(p) for p in query.limit(100).all()]})
    data = request.get_json(silent=True) or {}
    try:
        op, existing = _stock_operation(data)
        if existing:
            return _mobile_replay(existing)
        items = data.get("items") or []
        if isinstance(items, list):
            for item in items:
                _require_stock_shipping_method(item)
        purchase = create_stock_purchase(data, g.api_user.id)
        record_audit("stock_purchase.create", target_type="stock_purchase", target_id=purchase.id,
                     details={"reference": purchase.reference}, user=g.api_user)
        db.session.flush()
        return _mobile_finish(op, "stock_purchase_create", 201, stock_purchase_json(purchase))
    except StockCostingError as exc:
        db.session.rollback()
        return jsonify({"error": str(exc)}), 400


@api_bp.route("/v1/stock-purchases/<int:purchase_id>", methods=("GET", "PATCH", "DELETE"))
@require_api_token
def mobile_stock_purchase(purchase_id):
    purchase = StockPurchase.query.get_or_404(purchase_id)
    if request.method == "GET":
        return jsonify(stock_purchase_json(purchase))
    data = request.get_json(silent=True) or {}
    try:
        op, existing = _stock_operation(data)
        if existing:
            return _mobile_replay(existing)
        if request.method == "DELETE":
            reference = purchase.reference
            deleted = delete_stock_purchase(purchase, g.api_user.id)
            record_audit(
                "stock_purchase.delete", target_type="stock_purchase",
                target_id=deleted["id"], details={"reference": reference}, user=g.api_user,
            )
            return _mobile_finish(op, "stock_purchase_delete", 200, {"ok": True, **deleted})
        update_stock_purchase(purchase, data, g.api_user.id)
        record_audit("stock_purchase.update", target_type="stock_purchase", target_id=purchase.id,
                     details={"reference": purchase.reference}, user=g.api_user)
        db.session.flush()
        return _mobile_finish(op, "stock_purchase_update", 200, stock_purchase_json(purchase))
    except StockCostingError as exc:
        db.session.rollback()
        return jsonify({"error": str(exc)}), 400


@api_bp.route("/v1/stock-purchases/<int:purchase_id>/shipping-mode", methods=("POST",))
@require_api_token
def mobile_stock_purchase_shipping_mode(purchase_id):
    from app.models import StockPurchase
    from app.services.packing_orders import force_stock_intake_mode, PackingOrderError
    data = request.get_json(silent=True) or {}
    try:
        op, existing = _stock_operation(data)
        if existing:
            return _mobile_replay(existing)
        if data.get("confirm_majority_mode") is not True:
            raise PackingOrderError("Explicit handler confirmation is required before changing a stock intake's shipment mode.")
        purchase = StockPurchase.query.filter_by(id=purchase_id).with_for_update().first_or_404()
        old_mode = sorted({str(item.shipping_method or "sea") for item in purchase.items})
        updated = force_stock_intake_mode(
            purchase, data.get("target_mode"), g.api_user.id,
            data.get("peer_purchase_ids") or [],
        )
        record_audit(
            "stock_purchase.shipping_mode_corrected",
            target_type="stock_purchase", target_id=updated.id,
            details={"previous_modes": old_mode, "new_mode": data.get("target_mode"),
                     "reason": "Explicitly matched packing-order majority mode"},
            user=g.api_user,
        )
        db.session.flush()
        return _mobile_finish(op, "stock_purchase_shipping_mode", 200, stock_purchase_json(updated))
    except (PackingOrderError, StockCostingError) as exc:
        db.session.rollback()
        return jsonify({"error": str(exc)}), 400


@api_bp.route("/v1/stock-purchases/<int:purchase_id>/items", methods=("POST",))
@require_api_token
def mobile_stock_purchase_add_item(purchase_id):
    data = request.get_json(silent=True) or {}
    try:
        op, existing = _stock_operation(data)
        if existing:
            return _mobile_replay(existing)
        _require_stock_shipping_method(data)
        purchase = StockPurchase.query.filter_by(id=purchase_id).with_for_update().first_or_404()
        item = add_stock_purchase_item(purchase, data, g.api_user.id)
        record_audit("stock_purchase.item_added", target_type="stock_purchase",
                     target_id=purchase.id, details={"item_id": item.id}, user=g.api_user)
        db.session.flush()
        return _mobile_finish(op, "stock_purchase_add_item", 201, stock_purchase_json(purchase))
    except StockCostingError as exc:
        db.session.rollback()
        return jsonify({"error": str(exc)}), 400


@api_bp.route("/v1/stock-purchases/<int:purchase_id>/items/<int:item_id>", methods=("PATCH",))
@require_api_token
def mobile_stock_purchase_update_item(purchase_id, item_id):
    data = request.get_json(silent=True) or {}
    try:
        op, existing = _stock_operation(data)
        if existing:
            return _mobile_replay(existing)
        if "shipping_method" in data:
            _require_stock_shipping_method(data)
        purchase = StockPurchase.query.filter_by(id=purchase_id).with_for_update().first_or_404()
        item = update_stock_purchase_item(purchase, item_id, data, g.api_user.id)
        record_audit(
            "stock_purchase.item_corrected", target_type="stock_purchase",
            target_id=purchase.id, details={"item_id": item.id}, user=g.api_user,
        )
        db.session.flush()
        return _mobile_finish(op, "stock_purchase_item_update", 200, stock_purchase_json(purchase))
    except StockCostingError as exc:
        db.session.rollback()
        return jsonify({"error": str(exc)}), 400


@api_bp.route("/v1/stock-purchases/<int:purchase_id>/payments", methods=("POST",))
@require_api_token
def mobile_stock_purchase_payment(purchase_id):
    data = request.get_json(silent=True) or {}
    try:
        op, existing = _stock_operation(data)
        if existing:
            return _mobile_replay(existing)
        purchase = StockPurchase.query.filter_by(id=purchase_id).with_for_update().first_or_404()
        payment = record_stock_payment(purchase, data, g.api_user.id)
        record_audit("stock_purchase.payment", target_type="stock_purchase", target_id=purchase.id,
                     details={"payment_id": payment.id, "amount_ngn": str(payment.amount_ngn)}, user=g.api_user)
        db.session.flush()
        return _mobile_finish(op, "stock_purchase_payment", 201, {
            "payment_id": payment.id, "purchase": stock_purchase_json(purchase),
        })
    except StockCostingError as exc:
        db.session.rollback()
        return jsonify({"error": str(exc)}), 400


@api_bp.route("/v1/stock-purchases/<int:purchase_id>/expenses", methods=("POST",))
@require_api_token
def mobile_stock_purchase_expense(purchase_id):
    data = request.get_json(silent=True) or {}
    try:
        op, existing = _stock_operation(data)
        if existing:
            return _mobile_replay(existing)
        purchase = StockPurchase.query.filter_by(id=purchase_id).with_for_update().first_or_404()
        expense = record_stock_expense(purchase, data, g.api_user.id)
        record_audit("stock_purchase.expense", target_type="stock_purchase", target_id=purchase.id,
                     details={"expense_id": expense.id, "category": expense.category,
                              "amount_ngn": str(expense.amount_ngn)}, user=g.api_user)
        db.session.flush()
        return _mobile_finish(op, "stock_purchase_expense", 201, {
            "expense_id": expense.id, "purchase": stock_purchase_json(purchase),
        })
    except StockCostingError as exc:
        db.session.rollback()
        return jsonify({"error": str(exc)}), 400


@api_bp.route("/v1/stock-purchases/<int:purchase_id>/receipts", methods=("POST",))
@require_api_token
def mobile_stock_purchase_receipt(purchase_id):
    data = request.get_json(silent=True) or {}
    try:
        op, existing = _stock_operation(data)
        if existing:
            return _mobile_replay(existing)
        purchase = StockPurchase.query.filter_by(id=purchase_id).with_for_update().first_or_404()
        receipt = receive_stock(purchase, data, g.api_user.id)
        record_audit("stock_purchase.received", target_type="stock_purchase", target_id=purchase.id,
                     details={"receipt_id": receipt.id, "quantity_received": receipt.quantity_received}, user=g.api_user)
        db.session.flush()
        return _mobile_finish(op, "stock_purchase_receipt", 201, {
            "receipt_id": receipt.id, "purchase": stock_purchase_json(purchase),
        })
    except StockCostingError as exc:
        db.session.rollback()
        return jsonify({"error": str(exc)}), 400


@api_bp.route("/v1/stock-purchases/<int:purchase_id>/receipts/<int:receipt_id>/sale-ready", methods=("POST",))
@require_api_token
def mobile_stock_sale_ready(purchase_id, receipt_id):
    data = request.get_json(silent=True) or {}
    try:
        op, existing = _stock_operation(data)
        if existing:
            return _mobile_replay(existing)
        purchase = StockPurchase.query.filter_by(id=purchase_id).with_for_update().first_or_404()
        lots = mark_stock_sale_ready(purchase, receipt_id, data, g.api_user.id)
        record_audit("stock_purchase.sale_ready", target_type="stock_purchase", target_id=purchase.id,
                     details={"receipt_id": receipt_id, "lot_ids": [lot.id for lot in lots]}, user=g.api_user)
        db.session.flush()
        return _mobile_finish(op, "stock_purchase_sale_ready", 201, {
            "lots": inventory_lots_json(lots), "purchase": stock_purchase_json(purchase),
        })
    except StockCostingError as exc:
        db.session.rollback()
        return jsonify({"error": str(exc)}), 400



# ---------------------------------------------------------------------------
# STOCK INTAKE PACKING ORDERS — consolidate intakes and share packing costs.
# ---------------------------------------------------------------------------
@api_bp.route("/v1/packing-orders", methods=("GET", "POST"))
@require_api_token
def mobile_packing_orders():
    from app.services.packing_orders import (
        create_packing_order, list_packing_orders, packing_order_json, PackingOrderError,
    )
    if request.method == "GET":
        return jsonify({"packing_orders": list_packing_orders()})
    data = request.get_json(silent=True) or {}
    try:
        op, existing = _stock_operation(data)
        if existing:
            return _mobile_replay(existing)
        order = create_packing_order(data, g.api_user.id)
        record_audit("packing_order.create", target_type="packing_order", target_id=order.id,
                     details={"reference": order.reference}, user=g.api_user)
        db.session.flush()
        return _mobile_finish(op, "packing_order_create", 201, packing_order_json(order))
    except PackingOrderError as exc:
        db.session.rollback()
        return jsonify({"error": str(exc)}), 400


@api_bp.route("/v1/packing-orders/<int:order_id>", methods=("GET",))
@require_api_token
def mobile_packing_order(order_id):
    from app.models import PackingOrder
    from app.services.packing_orders import packing_order_json
    order = PackingOrder.query.get_or_404(order_id)
    return jsonify(packing_order_json(order))


@api_bp.route("/v1/packing-orders/<int:order_id>/purchases", methods=("POST",))
@require_api_token
def mobile_packing_order_add_purchase(order_id):
    from app.models import PackingOrder
    from app.services.packing_orders import add_purchase_to_packing_order, packing_order_json, PackingOrderError
    data = request.get_json(silent=True) or {}
    try:
        op, existing = _stock_operation(data)
        if existing:
            return _mobile_replay(existing)
        purchase_id = int(data.get("purchase_id"))
        order = PackingOrder.query.filter_by(id=order_id).with_for_update().first_or_404()
        updated = add_purchase_to_packing_order(order, purchase_id, g.api_user.id)
        record_audit("packing_order.purchase_added", target_type="packing_order", target_id=order.id,
                     details={"purchase_id": purchase_id}, user=g.api_user)
        db.session.flush()
        return _mobile_finish(op, "packing_order_purchase_add", 200, packing_order_json(updated))
    except (PackingOrderError, TypeError, ValueError) as exc:
        db.session.rollback()
        return jsonify({"error": str(exc)}), 400


@api_bp.route("/v1/packing-orders/<int:order_id>/purchases/<int:purchase_id>", methods=("DELETE",))
@require_api_token
def mobile_packing_order_remove_purchase(order_id, purchase_id):
    from app.models import PackingOrder
    from app.services.packing_orders import remove_purchase_from_packing_order, packing_order_json, PackingOrderError
    try:
        order = PackingOrder.query.filter_by(id=order_id).with_for_update().first_or_404()
        updated = remove_purchase_from_packing_order(order, purchase_id, g.api_user.id)
        record_audit("packing_order.purchase_removed", target_type="packing_order", target_id=order.id,
                     details={"purchase_id": purchase_id}, user=g.api_user)
        db.session.commit()
        return jsonify(packing_order_json(updated))
    except PackingOrderError as exc:
        db.session.rollback()
        return jsonify({"error": str(exc)}), 400



@api_bp.route("/v1/packing-orders/<int:order_id>/payments", methods=("POST",))
@require_api_token
def mobile_packing_order_payment(order_id):
    from app.models import PackingOrder
    from app.services.packing_orders import record_packing_order_payment, packing_order_json, PackingOrderError
    data = request.get_json(silent=True) or {}
    try:
        op, existing = _stock_operation(data)
        if existing:
            return _mobile_replay(existing)
        order = PackingOrder.query.filter_by(id=order_id).with_for_update().first_or_404()
        result = record_packing_order_payment(order, data, g.api_user.id)
        record_audit(
            "packing_order.payment", target_type="packing_order", target_id=order.id,
            details={"amount_ngn": result["amount_ngn"], "allocations": result["allocations"]},
            user=g.api_user,
        )
        db.session.flush()
        return _mobile_finish(op, "packing_order_payment", 201, {
            "payment": result, "packing_order": packing_order_json(order),
        })
    except PackingOrderError as exc:
        db.session.rollback()
        return jsonify({"error": str(exc)}), 400


@api_bp.route("/v1/packing-orders/<int:order_id>/expenses", methods=("POST",))
@require_api_token
def mobile_packing_order_expense(order_id):
    from app.models import PackingOrder
    from app.services.packing_orders import record_packing_order_expense, packing_order_json, PackingOrderError
    data = request.get_json(silent=True) or {}
    try:
        op, existing = _stock_operation(data)
        if existing:
            return _mobile_replay(existing)
        order = PackingOrder.query.filter_by(id=order_id).with_for_update().first_or_404()
        expense = record_packing_order_expense(order, data, g.api_user.id)
        record_audit("packing_order.expense", target_type="packing_order", target_id=order.id,
                     details={"expense_id": expense.id, "amount_ngn": str(expense.amount_ngn)}, user=g.api_user)
        db.session.flush()
        return _mobile_finish(op, "packing_order_expense", 201, packing_order_json(order))
    except PackingOrderError as exc:
        db.session.rollback()
        return jsonify({"error": str(exc)}), 400


@api_bp.route("/v1/packing-orders/<int:order_id>/packed", methods=("POST",))
@require_api_token
def mobile_packing_order_mark_packed(order_id):
    from app.models import PackingOrder
    from app.services.packing_orders import mark_packing_order_packed, packing_order_json, PackingOrderError
    data = request.get_json(silent=True) or {}
    try:
        op, existing = _stock_operation(data)
        if existing:
            return _mobile_replay(existing)
        order = PackingOrder.query.filter_by(id=order_id).with_for_update().first_or_404()
        mark_packing_order_packed(order, g.api_user.id)
        record_audit("packing_order.packed", target_type="packing_order", target_id=order.id,
                     details={"reference": order.reference}, user=g.api_user)
        db.session.flush()
        return _mobile_finish(op, "packing_order_packed", 200, packing_order_json(order))
    except PackingOrderError as exc:
        db.session.rollback()
        return jsonify({"error": str(exc)}), 400


@api_bp.route("/v1/inventory/lots", methods=("GET",))
@require_api_token
def mobile_inventory_lots():
    query = InventoryLot.query.filter(InventoryLot.remaining_quantity > 0)
    product_id = request.args.get("product_id", type=int)
    if product_id:
        query = query.filter_by(product_id=product_id)
    lots = query.order_by(InventoryLot.sale_ready_at.asc(), InventoryLot.id.asc()).limit(500).all()
    return jsonify({"lots": inventory_lots_json(lots)})
