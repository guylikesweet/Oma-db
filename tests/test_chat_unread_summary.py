"""The global chat launcher should poll tiny unread summaries, not message history."""

from datetime import datetime

from werkzeug.security import generate_password_hash

from app import create_app, db
from app.models import ChatMessage, User


class TestConfig:
    SECRET_KEY = "chat-unread-summary-test"
    SQLALCHEMY_DATABASE_URI = "sqlite:///:memory:"
    SQLALCHEMY_TRACK_MODIFICATIONS = False
    TESTING = True


def test_chat_unread_summary_returns_counts_without_message_bodies():
    app = create_app(TestConfig)
    with app.app_context():
        db.create_all()
        owner = User(
            username="chat-owner",
            password_hash=generate_password_hash("owner-password-123"),
            role="admin",
            is_primary_admin=True,
            is_active=True,
        )
        teammate = User(
            username="chat-teammate",
            password_hash=generate_password_hash("teammate-password-123"),
            role="staff",
            is_active=True,
        )
        db.session.add_all([owner, teammate])
        db.session.commit()
        owner_id = owner.id
        teammate_id = teammate.id

    client = app.test_client()
    login = client.post(
        "/api/v1/auth/login",
        json={
            "username": "chat-owner",
            "password": "owner-password-123",
            "device_id": "chat-test-device",
            "device_name": "Chat test",
        },
    )
    assert login.status_code == 200
    headers = {"Authorization": f"Bearer {login.get_json()['token']}"}

    with app.app_context():
        own = ChatMessage(sender_user_id=owner_id, content="My own message")
        first_unread = ChatMessage(sender_user_id=teammate_id, content="Unread one")
        deleted = ChatMessage(
            sender_user_id=teammate_id,
            content="Deleted message",
            deleted_at=datetime.utcnow(),
        )
        second_unread = ChatMessage(sender_user_id=teammate_id, content="Unread two")
        db.session.add_all([own, first_unread, deleted, second_unread])
        db.session.commit()
        own_id = own.id
        latest_id = second_unread.id

    response = client.get(
        f"/api/v1/chat/unread-summary?after_id={own_id}",
        headers=headers,
    )
    assert response.status_code == 200
    assert response.get_json() == {
        "latest_message_id": latest_id,
        "unread_count": 2,
    }

    caught_up = client.get(
        f"/api/v1/chat/unread-summary?after_id={latest_id}",
        headers=headers,
    )
    assert caught_up.status_code == 200
    assert caught_up.get_json()["unread_count"] == 0
