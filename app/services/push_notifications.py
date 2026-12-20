"""Stage 4 push notifications.

Firebase Cloud Messaging is used because Cloud Messaging is a no-cost Firebase
product. The database keeps an outbox so a committed business event is not
lost just because FCM is temporarily unavailable.

Server configuration:
  FIREBASE_CREDENTIALS_JSON = service-account JSON string
  FIREBASE_SERVICE_ACCOUNT_JSON = accepted alias for the same value
"""

import json
import logging
import os
from datetime import datetime, timedelta

from sqlalchemy import select

from app import db
from app.models import NotificationOutbox, PushDevice, User, ShipmentBatch

log = logging.getLogger(__name__)

# A notification that keeps failing is marked "failed" after this many flushes.
MAX_ATTEMPTS = 5
# A notification still pending after this long is stale and is retired, so the
# outbox cannot fill up with rows nobody can receive.
PENDING_EXPIRY = timedelta(days=7)

_firebase_app = None
_warned_missing_credentials = False


def _firebase():
    global _firebase_app, _warned_missing_credentials
    if _firebase_app is not None:
        return _firebase_app

    credentials_json = (
        os.environ.get("FIREBASE_CREDENTIALS_JSON", "").strip()
        or os.environ.get("FIREBASE_SERVICE_ACCOUNT_JSON", "").strip()
    )
    if not credentials_json:
        if not _warned_missing_credentials:
            log.warning(
                "Push notifications are disabled: FIREBASE_CREDENTIALS_JSON "
                "is not set on the server."
            )
            _warned_missing_credentials = True
        return None

    try:
        import firebase_admin
        from firebase_admin import credentials
        _firebase_app = firebase_admin.get_app()
    except Exception:
        try:
            import firebase_admin
            from firebase_admin import credentials
            info = json.loads(credentials_json)
            _firebase_app = firebase_admin.initialize_app(
                credentials.Certificate(info)
            )
        except Exception as exc:
            log.error("Firebase could not be initialised: %s", exc)
            return None

    return _firebase_app


def _push_user_ids(exclude_user_id=None):
    """Return users that actually have an enabled mobile push registration."""
    query = (
        db.session.query(PushDevice.user_id)
        .filter(PushDevice.enabled.is_(True))
    )
    if exclude_user_id is not None:
        query = query.filter(PushDevice.user_id != exclude_user_id)

    # Notifications are intentionally sent to all enabled registered users
    # unless the actor is explicitly excluded.
    return list(dict.fromkeys(row[0] for row in query.all()))


def queue_change_notification(
    *,
    actor_user_id=None,
    recipient_user_ids=None,
    event_type,
    title,
    body,
    data=None,
    sound="scanner_beep",
):
    """Queue a meaningful-change notification for the requested recipients.

    If recipient_user_ids is omitted, every enabled registered device receives
    the notification. Specific events can instead target only admins or the
    affected user.
    """
    payload = dict(data or {})
    payload.setdefault("type", event_type)
    payload.setdefault("sound", sound)

    user_ids = (
        list(dict.fromkeys(recipient_user_ids))
        if recipient_user_ids is not None
        else _push_user_ids(exclude_user_id=actor_user_id)
    )

    for user_id in user_ids:
        queue_user_notification(
            user_id,
            event_type=event_type,
            title=title,
            body=body,
            data=payload,
        )


def queue_chat_message_notifications(message, *, special_user_ids=None):
    """Queue one chat notification for every active user.

    Users who were mentioned or whose message was replied to receive a more
    specific notification instead of the generic chat notification.
    """
    special_user_ids = set(special_user_ids or ())
    sender_name = "Annie" if getattr(message.sender, "is_system", False) else getattr(message.sender, "username", "Someone")
    preview = " ".join((message.content or "").split())
    if not preview and getattr(message, "attachment_data", None):
        preview = "📷 Photo"
    if not preview:
        preview = "New message"
    if len(preview) > 180:
        preview = preview[:177].rstrip() + "..."

    active_users = (
        User.query.filter(
            User.is_active.is_(True),
            User.is_system.is_(False),
        ).with_entities(User.id)
        .all()
    )

    for (user_id,) in active_users:
        # Never notify the sender about their own message. Other team members
        # get the sender name in the title and the actual message content in
        # the notification body.
        if user_id == message.sender_user_id:
            continue

        if user_id in special_user_ids:
            reasons = []
            if any(mention.user_id == user_id for mention in message.mentions):
                reasons.append("mentioned you")
            if message.reply_to is not None and message.reply_to.sender_user_id == user_id:
                reasons.append("replied to your message")
            if len(reasons) == 2:
                title = f"{sender_name} mentioned you and replied to you"
            elif reasons:
                title = f"{sender_name} {reasons[0]}"
            else:
                title = f"{sender_name} sent you a chat message"
        else:
            title = f"New chat message from {sender_name}"

        queue_user_notification(
            user_id,
            event_type="chat_message",
            title=title,
            body=preview,
            data={
                "type": "chat_message",
                "chat_message_id": str(message.id),
                "sender_user_id": str(message.sender_user_id),
                "sender_username": sender_name,
                "sender_avatar_url": (
                    f"/api/v1/users/{message.sender.id}/avatar"
                    if getattr(message.sender, "profile_photo_data", None)
                    else ""
                ),
                "message_content": preview,
                "reply_to_id": str(message.reply_to_id or ""),
                "sound": "chat_message",
            },
        )



def queue_chat_reaction_notification(message, *, actor_user_id):
    """Queue a push notification for the author of a message when another user reacts."""
    recipient_user_id = message.sender_user_id
    if not recipient_user_id or recipient_user_id == actor_user_id:
        return

    actor = User.query.get(actor_user_id)
    actor_name = getattr(actor, "username", "Someone") or "Someone"
    emoji = getattr(message, "_reaction_emoji", None) or "👍"

    queue_user_notification(
        recipient_user_id,
        event_type="chat_reaction",
        title=f"{actor_name} reacted to your message",
        body=f"{emoji} {actor_name} reacted to your message.",
        data={
            "type": "chat_reaction",
            "chat_message_id": str(message.id),
            "sender_user_id": str(actor_user_id),
            "sender_username": actor_name,
            "reaction_emoji": emoji,
            "sound": "chat_message",
        },
    )

def queue_batch_arrival(batch, exclude_user_id=None):
    """Queue the specialized air/sea arrival notification for other registered users."""
    mode = "air" if batch.is_air else "sea"
    sound = "airport_arrival" if mode == "air" else "ship_horn"
    title = f"{batch.mode_label} shipment arrived"
    body = f"{batch.name} has arrived and is ready for shipping settlement."

    for user_id in _push_user_ids(exclude_user_id=exclude_user_id):
        queue_user_notification(
            user_id,
            event_type="batch_arrival",
            title=title,
            body=body,
            data={
                "type": "batch_arrival",
                "batch_id": str(batch.id),
                "transport_mode": batch.transport_mode,
                "sound": sound,
            },
        )


def queue_user_notification(
    user_id,
    *,
    event_type,
    title,
    body,
    data=None,
):
    """Queue a notification for one user in the same DB transaction."""
    payload = dict(data or {})
    payload.setdefault("type", event_type)
    db.session.add(
        NotificationOutbox(
            event_type=event_type,
            target_user_id=user_id,
            title=title,
            body=body,
            data_json=payload,
        )
    )



def send_test_notification(user_id):
    """Send a direct visible FCM notification to a user's enabled devices."""
    app = _firebase()
    if app is None:
        raise RuntimeError(
            "Firebase is not configured or could not be initialized on the server."
        )

    from firebase_admin import messaging

    devices = PushDevice.query.filter_by(
        user_id=user_id,
        enabled=True,
    ).all()
    if not devices:
        return {
            "sent": 0,
            "devices": 0,
            "errors": ["No enabled push device is registered for this account."],
        }

    sent = 0
    errors = []
    for device in devices:
        try:
            message = messaging.Message(
                token=device.token,
                notification=messaging.Notification(
                    title="OmaSales push test",
                    body="Push notifications are working on this device.",
                ),
                data={
                    "type": "push_test",
                    "title": "OmaSales push test",
                    "body": "Push notifications are working on this device.",
                    "notification_id": "test-device-%s" % device.id,
                    "sound": "scanner_beep",
                },
                android=messaging.AndroidConfig(
                    priority="high",
                    notification=messaging.AndroidNotification(
                        title="OmaSales push test",
                        body="Push notifications are working on this device.",
                        **(
                            {"channel_id": "oma_scanner_v3"}
                            if (
                                device.platform == "android"
                                and device.notification_channel_version == "v3"
                            )
                            else {}
                        ),
                    ),
                ),
            )
            messaging.send(message, app=app)
            device.last_seen_at = datetime.utcnow()
            sent += 1
        except Exception as exc:
            errors.append(str(exc)[:4000])
            try:
                if isinstance(exc, messaging.UnregisteredError):
                    device.enabled = False
            except Exception:
                pass

    db.session.commit()
    return {
        "sent": sent,
        "devices": len(devices),
        "errors": errors,
    }

def flush_outbox(limit=100):
    """Claim pending outbox rows atomically, then deliver with bounded retries.

    A short claim lease prevents two Render workers from sending the same
    notification concurrently. Stale claims are returned to the pending queue
    after a worker crash, while a committed send is never retried.
    """
    app = _firebase()
    if app is None:
        return 0

    from firebase_admin import messaging

    now = datetime.utcnow()

    # Expire old pending rows and recover claims abandoned by a crashed worker.
    NotificationOutbox.query.filter(
        NotificationOutbox.status == "pending",
        NotificationOutbox.created_at < now - PENDING_EXPIRY,
    ).update({"status": "expired"}, synchronize_session=False)
    NotificationOutbox.query.filter(
        NotificationOutbox.status == "sending",
        NotificationOutbox.claimed_at.isnot(None),
        NotificationOutbox.claimed_at < now - timedelta(minutes=10),
    ).update(
        {"status": "pending", "claimed_at": None},
        synchronize_session=False,
    )

    users_with_devices = select(PushDevice.user_id).where(
        PushDevice.enabled.is_(True)
    )
    claim_time = datetime.utcnow()
    candidate_ids = (
        db.session.query(NotificationOutbox.id)
        .filter(
            NotificationOutbox.status == "pending",
            NotificationOutbox.target_user_id.in_(users_with_devices),
        )
        .order_by(NotificationOutbox.id.asc())
        .limit(max(1, min(int(limit), 500)))
        .subquery()
    )
    claimed = (
        NotificationOutbox.query
        .filter(
            NotificationOutbox.id.in_(candidate_ids),
            NotificationOutbox.status == "pending",
        )
        .update(
            {
                "status": "sending",
                "claimed_at": claim_time,
            },
            synchronize_session=False,
        )
    )
    # Commit the claim before network I/O so another worker cannot select the
    # same pending rows while FCM calls are in flight.
    db.session.commit()
    if not claimed:
        return 0

    sent = 0
    rows = (
        NotificationOutbox.query
        .filter_by(status="sending", claimed_at=claim_time)
        .order_by(NotificationOutbox.id.asc())
        .all()
    )

    for row in rows:
        devices = PushDevice.query.filter_by(
            user_id=row.target_user_id,
            enabled=True,
        ).all()

        if not devices:
            # Recipient lost their last device since the query ran; leave the
            # row pending (it expires on its own if they never return).
            continue

        data = {
            str(k): str(v)
            for k, v in (row.data_json or {}).items()
        }
        data["title"] = row.title
        data["body"] = row.body
        data["notification_id"] = str(row.id)

        successful = 0
        last_error = None

        for device in devices:
            try:
                # Only current Android builds advertise support for the
                # explicit stable channels. Legacy devices intentionally omit
                # channel_id so FCM keeps the legacy/default Android behavior.
                mode = str(data.get("transport_mode", "")).lower()
                event_type = str(data.get("type", row.event_type)).lower()
                android_channel_id = None
                if (
                    device.platform == "android"
                    and device.notification_channel_version == "v3"
                ):
                    if event_type in {"chat_message", "chat_reaction"}:
                        android_channel_id = "oma_chat_v3"
                    elif mode == "air":
                        android_channel_id = "oma_arrival_air_v3"
                    elif mode == "sea":
                        android_channel_id = "oma_arrival_sea_v3"
                    else:
                        android_channel_id = "oma_scanner_v3"

                message = messaging.Message(
                    token=device.token,
                    data=data,
                    android=messaging.AndroidConfig(
                        priority="high",
                        notification=messaging.AndroidNotification(
                            title=row.title,
                            body=row.body,
                            tag=str(row.id),
                            **({"channel_id": android_channel_id} if android_channel_id else {}),
                        ),
                    ),
                    apns=messaging.APNSConfig(
                        headers={
                            "apns-push-type": "alert",
                            "apns-priority": "10",
                            "apns-collapse-id": str(row.id)[:64],
                        },
                        payload=messaging.APNSPayload(
                            aps=messaging.Aps(
                                alert=messaging.ApsAlert(
                                    title=row.title,
                                    body=row.body,
                                ),
                                sound="default",
                                content_available=True,
                            ),
                        ),
                    ),
                )
                messaging.send(message, app=app)
                device.last_seen_at = datetime.utcnow()
                sent += 1
                successful += 1
            except Exception as exc:
                last_error = str(exc)[:4000]
                try:
                    if isinstance(exc, messaging.UnregisteredError):
                        device.enabled = False
                except Exception:
                    pass

        row.claimed_at = None
        if successful:
            row.status = "sent"
            row.sent_at = datetime.utcnow()
            if last_error:
                # Some other device failed; keep the note but do not retry.
                row.last_error = last_error
        else:
            row.attempts = (row.attempts or 0) + 1
            row.last_error = last_error
            if row.attempts >= MAX_ATTEMPTS:
                row.status = "failed"
            else:
                row.status = "pending"

    db.session.commit()
    return sent
