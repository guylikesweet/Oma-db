"""Notification inbox, push registration, and operational diagnostics routes."""

from datetime import datetime

from flask import Blueprint, current_app, g, jsonify, request
from sqlalchemy import text as sa_text
from werkzeug.exceptions import RequestEntityTooLarge

from app import db
from app.access import require_admin_api
from app.api import require_api_token
notifications_bp = Blueprint(
    "notifications_api",
    __name__,
    url_prefix="/api",
)

@notifications_bp.before_request
def notifications_mutations_require_json_objects():
    """Keep malformed JSON shapes from reaching handlers that call dict methods."""
    if request.method in {"POST", "PUT", "PATCH", "DELETE"} and request.is_json:
        payload = request.get_json(silent=True)
        if not isinstance(payload, dict):
            return jsonify({"error": "Request body must be a JSON object."}), 400



@notifications_bp.errorhandler(RequestEntityTooLarge)
def notifications_request_too_large(error):
    request_id = getattr(g, "request_id", "unknown")
    current_app.logger.warning(
        "Notifications API request too large request_id=%s",
        request_id,
    )
    return jsonify({
        "error": "Request is too large.",
        "message": "Reduce the upload size and try again.",
        "request_id": request_id,
    }), 413


@notifications_bp.errorhandler(429)
def notifications_rate_limited(error):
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


@notifications_bp.errorhandler(500)
def notifications_internal_server_error(error):
    request_id = getattr(g, "request_id", "unknown")
    current_app.logger.exception(
        "Unhandled notifications API exception request_id=%s",
        request_id,
    )
    try:
        db.session.rollback()
    except Exception:
        current_app.logger.exception(
            "Database rollback failed while handling notifications API error request_id=%s",
            request_id,
        )
    return jsonify({
        "error": "Internal server error.",
        "message": "The server could not complete this request.",
        "request_id": request_id,
    }), 500


from app.models import (
    AnnieReplyTask,
    AuditLog,
    ChatMessage,
    MobileChange,
    MobileOperation,
    NotificationOutbox,
    PushDevice,
    User,
)

@notifications_bp.route("/v1/notifications/register-device", methods=("POST",))
@require_api_token
def register_push_device():
    data = request.get_json(silent=True) or {}
    token = str(data.get("token") or "").strip()
    platform = str(data.get("platform") or "android").strip().lower()
    channel_version = str(data.get("notification_channel_version") or "").strip()[:20] or None
    if not token:
        return jsonify({"error": "Push token is required."}), 400
    if platform not in {"android", "web"}:
        return jsonify({"error": "Unsupported notification platform."}), 400

    # FCM rotates registration tokens. Retire/replace only a previous token
    # owned by the authenticated user; never disable another user's device.
    previous_token = str(data.get("previous_token") or "").strip()
    previous_device = None
    if previous_token and previous_token != token:
        previous_device = PushDevice.query.filter_by(
            token=previous_token,
            user_id=g.api_user.id,
        ).first()

    device = PushDevice.query.filter_by(token=token).first()
    if device is None and previous_device is not None:
        device = previous_device
        device.token = token
    elif device is None:
        device = PushDevice(
            user_id=g.api_user.id,
            token=token,
            platform=platform,
            notification_channel_version=channel_version,
            enabled=True,
            last_seen_at=datetime.utcnow(),
        )
        db.session.add(device)
    elif previous_device is not None and previous_device.id != device.id:
        previous_device.enabled = False

    device.user_id = g.api_user.id
    device.platform = platform
    device.notification_channel_version = channel_version
    device.enabled = True
    device.last_seen_at = datetime.utcnow()

    db.session.commit()
    try:
        from app.services.push_notifications import flush_outbox
        flush_outbox()
    except Exception:
        current_app.logger.exception(
            "Push outbox flush after device registration failed"
        )
    return jsonify({"registered": True})

@notifications_bp.route("/v1/notifications/test", methods=("POST",))
@require_api_token
def test_push_notification():
    """Send a direct FCM test notification to this account's devices."""
    from app.services.push_notifications import send_test_notification

    try:
        result = send_test_notification(g.api_user.id)
        status = 200 if result["sent"] > 0 else 503
        return jsonify(result), status
    except Exception as exc:
        current_app.logger.exception("Push notification test failed")
        return jsonify({
            "sent": 0,
            "devices": 0,
            "error": str(exc),
        }), 503


@notifications_bp.route("/v1/notifications", methods=("GET",))
@require_api_token
def mobile_notifications():
    """Return the signed-in user's durable notification inbox."""
    limit = min(max(request.args.get("limit", 40, type=int) or 40, 1), 100)
    before_id = request.args.get("before_id", type=int)
    base_query = NotificationOutbox.query.filter_by(
        target_user_id=g.api_user.id,
    )
    unread_count = base_query.filter(
        NotificationOutbox.read_at.is_(None),
    ).count()
    query = base_query
    if before_id:
        query = query.filter(NotificationOutbox.id < before_id)
    rows = (
        query.order_by(NotificationOutbox.id.desc())
        .limit(limit + 1)
        .all()
    )
    has_more = len(rows) > limit
    rows = rows[:limit]
    return jsonify({
        "items": [
            {
                "id": row.id,
                "event_type": row.event_type,
                "title": row.title,
                "body": row.body,
                "data": row.data_json or {},
                "status": row.status,
                "created_at": row.created_at.isoformat() if row.created_at else None,
                "sent_at": row.sent_at.isoformat() if row.sent_at else None,
                "read_at": row.read_at.isoformat() if row.read_at else None,
                "is_read": row.read_at is not None,
            }
            for row in rows
        ],
        "unread_count": unread_count,
        "next_cursor": rows[-1].id if has_more and rows else None,
    })


@notifications_bp.route("/v1/notifications/<int:notification_id>/read", methods=("POST",))
@require_api_token
def mark_notification_read(notification_id):
    """Mark one inbox item read, scoped strictly to the current account."""
    row = NotificationOutbox.query.filter_by(
        id=notification_id,
        target_user_id=g.api_user.id,
    ).first()
    if row is None:
        return jsonify({"error": "Notification not found."}), 404
    if row.read_at is None:
        row.read_at = datetime.utcnow()
        db.session.commit()
    return jsonify({
        "id": row.id,
        "read_at": row.read_at.isoformat(),
        "is_read": True,
    })


@notifications_bp.route("/v1/notifications/read-all", methods=("POST",))
@require_api_token
def mark_all_notifications_read():
    """Idempotently mark all of the current user's inbox items as read."""
    now = datetime.utcnow()
    updated = NotificationOutbox.query.filter_by(
        target_user_id=g.api_user.id,
    ).filter(
        NotificationOutbox.read_at.is_(None),
    ).update(
        {NotificationOutbox.read_at: now},
        synchronize_session=False,
    )
    db.session.commit()
    return jsonify({"updated": updated, "is_read": True})


@notifications_bp.route("/v1/diagnostics/overview", methods=("GET",))
@require_api_token
@require_admin_api
def mobile_diagnostics_overview():
    """Return a safe operational snapshot for the authenticated administrator."""
    try:
        db.session.execute(sa_text("SELECT 1"))
        database_status = "ok"
    except Exception:
        db.session.rollback()
        current_app.logger.exception("Admin diagnostics database probe failed")
        return jsonify({
            "status": "degraded",
            "database": "unavailable",
        }), 503

    task_counts = {
        str(status): int(count)
        for status, count in (
            db.session.query(
                AnnieReplyTask.status,
                db.func.count(AnnieReplyTask.id),
            )
            .group_by(AnnieReplyTask.status)
            .all()
        )
    }
    notification_counts = {
        str(status): int(count)
        for status, count in (
            db.session.query(
                NotificationOutbox.status,
                db.func.count(NotificationOutbox.id),
            )
            .group_by(NotificationOutbox.status)
            .all()
        )
    }
    latest_chat_at = db.session.query(
        db.func.max(ChatMessage.created_at)
    ).scalar()
    latest_audit_at = db.session.query(
        db.func.max(AuditLog.created_at)
    ).scalar()
    latest_change_sequence = db.session.query(
        db.func.max(MobileChange.sequence)
    ).scalar()
    mobile_operation_counts = {
        str(status): int(count)
        for status, count in (
            db.session.query(
                MobileOperation.status,
                db.func.count(MobileOperation.id),
            )
            .group_by(MobileOperation.status)
            .all()
        )
    }
    failed_annie = (
        AnnieReplyTask.query
        .filter_by(status="failed")
        .order_by(AnnieReplyTask.id.desc())
        .limit(5)
        .all()
    )

    return jsonify({
        "status": "ok",
        "database": database_status,
        "active_users": User.query.filter_by(is_active=True, is_system=False).count(),
        "enabled_push_devices": PushDevice.query.filter_by(enabled=True).count(),
        "chat_messages": ChatMessage.query.count(),
        "latest_chat_at": latest_chat_at.isoformat() if latest_chat_at else None,
        "audit_log_entries": AuditLog.query.count(),
        "latest_audit_at": latest_audit_at.isoformat() if latest_audit_at else None,
        "mobile_change_rows": MobileChange.query.count(),
        "latest_mobile_change_sequence": int(latest_change_sequence) if latest_change_sequence is not None else None,
        "mobile_operation_statuses": mobile_operation_counts,
        "notification_outbox": notification_counts,
        "annie_reply_tasks": task_counts,
        "recent_failed_annie_tasks": [
            {
                "id": task.id,
                "attempts": task.attempts,
                "created_at": task.created_at.isoformat() if task.created_at else None,
                "last_error": (task.last_error or "")[:1000],
            }
            for task in failed_annie
        ],
    })


@notifications_bp.route("/v1/diagnostics/annie/tasks/<int:task_id>/retry", methods=("POST",))
@require_api_token
@require_admin_api
def retry_annie_reply_task(task_id):
    """Retry one failed Annie task after an administrator reviews its error."""
    task = AnnieReplyTask.query.filter_by(
        id=task_id,
        status="failed",
    ).first()
    if task is None:
        return jsonify({"error": "Failed Annie task not found."}), 404
    task.status = "pending"
    task.attempts = 0
    task.claimed_at = None
    task.processed_at = None
    task.last_error = None
    db.session.commit()
    try:
        from app.services.annie import schedule_annie_reply_processing
        schedule_annie_reply_processing(current_app._get_current_object())
    except Exception:
        current_app.logger.exception(
            "Could not schedule retried Annie task %s",
            task_id,
        )
    return jsonify({"id": task.id, "status": task.status, "queued": True})


@notifications_bp.route("/v1/notifications/diagnostic", methods=("GET",))
@require_api_token
def push_notification_diagnostic():
    """Safe push-health information for the currently authenticated account."""
    from app.services.push_notifications import _firebase

    devices = PushDevice.query.filter_by(user_id=g.api_user.id).all()
    pending = NotificationOutbox.query.filter_by(
        target_user_id=g.api_user.id,
        status="pending",
    ).count()
    failed = NotificationOutbox.query.filter_by(
        target_user_id=g.api_user.id,
        status="failed",
    ).count()
    recent_errors = [
        {
            "id": row.id,
            "event_type": row.event_type,
            "status": row.status,
            "attempts": row.attempts,
            "last_error": row.last_error,
        }
        for row in (
            NotificationOutbox.query
            .filter(
                NotificationOutbox.target_user_id == g.api_user.id,
                NotificationOutbox.last_error.isnot(None),
            )
            .order_by(NotificationOutbox.id.desc())
            .limit(10)
            .all()
        )
    ]

    return jsonify({
        "firebase_configured": _firebase() is not None,
        "devices": [
            {
                "id": device.id,
                "platform": device.platform,
                "enabled": bool(device.enabled),
                "channel_version": device.notification_channel_version,
                "last_seen_at": device.last_seen_at.isoformat() if device.last_seen_at else None,
            }
            for device in devices
        ],
        "pending_outbox": pending,
        "failed_outbox": failed,
        "recent_errors": recent_errors,
    })


@notifications_bp.route("/v1/notifications/unregister-device", methods=("POST",))
@require_api_token
def unregister_push_device():
    data = request.get_json(silent=True) or {}
    token = str(data.get("token") or "").strip()
    if token:
        PushDevice.query.filter_by(
            token=token,
            user_id=g.api_user.id,
        ).update({"enabled": False})
        db.session.commit()
    return jsonify({"registered": False})


