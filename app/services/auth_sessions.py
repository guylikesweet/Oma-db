"""Shared API device-session invalidation helpers."""

from datetime import datetime

from app.models import ApiSession


def revoke_user_api_sessions(user_id, except_session_id=None):
    """Revoke every active API session for a user, optionally preserving one."""
    query = ApiSession.query.filter_by(user_id=user_id, revoked_at=None)
    if except_session_id is not None:
        query = query.filter(ApiSession.id != except_session_id)
    return int(
        query.update(
            {"revoked_at": datetime.utcnow()},
            synchronize_session=False,
        )
        or 0
    )
