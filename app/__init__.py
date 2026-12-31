from flask import Flask, redirect, url_for, render_template, request, g, jsonify, make_response, current_app
import click
from flask_sqlalchemy import SQLAlchemy
from flask_migrate import Migrate
from flask_login import LoginManager
from flask_cors import CORS
from flask_limiter import Limiter
from flask_limiter.util import get_remote_address
from app.csrf import init_csrf
from datetime import timedelta
from sqlalchemy import text as sa_text
from sqlalchemy.exc import DataError, IntegrityError, OperationalError
from werkzeug.exceptions import HTTPException
import os
import time
import uuid

db = SQLAlchemy()
migrate = Migrate()
login_manager = LoginManager()
limiter = Limiter(
    key_func=get_remote_address,
    default_limits=[],
    storage_uri=os.environ.get("RATELIMIT_STORAGE_URI", "memory://"),
    headers_enabled=True,
)


def create_app(config_object="config.Config"):
    app = Flask(__name__)
    app.config.from_object(config_object)
    app.permanent_session_lifetime = timedelta(minutes=30)

    @app.before_request
    def attach_request_id():
        """Give every request a short correlation ID for logs and support diagnostics."""
        incoming = (request.headers.get("X-Request-ID") or "").strip()
        g.request_id = incoming[:128] if incoming else uuid.uuid4().hex
        g.request_started_at = time.perf_counter()

    @app.before_request
    def validate_api_json_object():
        """Reject malformed/scalar JSON before endpoint code can raise AttributeError."""
        if (
            not request.path.startswith("/api/")
            or request.method not in {"POST", "PUT", "PATCH", "DELETE"}
            or not request.is_json
        ):
            return None
        raw = request.get_data(cache=True)
        if not raw.strip():
            return None
        payload = request.get_json(silent=True)
        if not isinstance(payload, dict):
            return jsonify({
                "error": "A JSON object is required.",
                "message": "Send the request fields as a JSON object.",
                "request_id": getattr(g, "request_id", "unknown"),
            }), 400
        return None

    @app.after_request
    def expose_request_id(response):
        response.headers["X-Request-ID"] = getattr(g, "request_id", "")
        request_started_at = getattr(g, "request_started_at", None)
        if request_started_at is not None:
            duration_ms = max(0.0, (time.perf_counter() - request_started_at) * 1000)
            response.headers.setdefault("Server-Timing", f"app;dur={duration_ms:.1f}")
            if response.status_code >= 500 or duration_ms >= 1000:
                current_app.logger.warning(
                    "slow_or_failed_request method=%s path=%s status=%s "
                    "duration_ms=%.1f request_id=%s",
                    request.method,
                    request.path,
                    response.status_code,
                    duration_ms,
                    getattr(g, "request_id", "unknown"),
                )
        response.headers.setdefault("X-Content-Type-Options", "nosniff")
        if request.is_secure or request.headers.get("X-Forwarded-Proto", "").split(",")[0].strip().lower() == "https":
            response.headers.setdefault(
                "Strict-Transport-Security",
                "max-age=31536000; includeSubDomains",
            )
        response.headers.setdefault("X-Frame-Options", "DENY")
        response.headers.setdefault("X-Permitted-Cross-Domain-Policies", "none")
        response.headers.setdefault("Referrer-Policy", "strict-origin-when-cross-origin")
        response.headers.setdefault(
            "Permissions-Policy",
            "camera=(), microphone=(self), geolocation=()",
        )

        # Same-origin static Next.js/Flutter workspace. Restrict framing,
        # plugins, forms and untrusted fetches while allowing Firebase messaging.
        if request.path.startswith("/webapp/") or request.path == "/firebase-messaging-sw.js":
            response.headers.setdefault(
                "Content-Security-Policy",
                "default-src 'self'; base-uri 'self'; object-src 'none'; "
                "frame-ancestors 'none'; form-action 'self'; "
                "script-src 'self' 'unsafe-inline' 'wasm-unsafe-eval' https://www.gstatic.com; "
                "style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; "
                "font-src 'self' data:; worker-src 'self' blob:; "
                "connect-src 'self' https://www.gstatic.com https://*.googleapis.com https://*.firebaseio.com "
                "wss://*.firebaseio.com; upgrade-insecure-requests",
            )

        if request.path.startswith("/static/") or request.path.startswith("/webapp/"):
            lower_path = request.path.lower()
            if not lower_path.endswith("/") and not lower_path.endswith("index.html"):
                response.headers.setdefault("Cache-Control", "public, max-age=86400")
        return response

    db.init_app(app)
    migrate.init_app(app, db)

    # Render's current production database has previously reported Alembic
    # revisions as applied while the physical schema was missing columns.
    # Repair the small set of critical runtime columns before ORM-backed
    # routes are registered. The guard is idempotent and production-only.
    # Run the defensive repair once in the actual web process, not every
    # time Flask CLI starts (db upgrade/current/seed-admin). Re-running it for
    # each CLI command needlessly acquires database locks during deploy builds.
    is_flask_cli = os.environ.get("FLASK_RUN_FROM_CLI", "").lower() == "true"
    if (
        os.environ.get("RENDER")
        and os.environ.get("DATABASE_URL")
        and not is_flask_cli
    ):
        from scripts.repair_runtime_schema import repair as repair_runtime_schema

        repair_runtime_schema()
    login_manager.init_app(app)
    limiter.init_app(app)
    init_csrf(app)
    login_manager.login_view = "auth.login"
    # /api/* is called from the mobile app (no browser, no CORS involved)
    # and now also from the Flutter Web build — browsers enforce CORS on
    # any cross-origin fetch, so without this every request from the web
    # build fails before it even reaches these routes. Every /api/* route
    # authenticates via an Authorization: Bearer <token> header, not
    # cookies, so an open origin policy here doesn't expose any session.
    cors_env = os.environ.get("OMA_CORS_ORIGINS", "").strip()
    if cors_env:
        cors_origins = [
            origin.strip()
            for origin in cors_env.split(",")
            if origin.strip()
        ]
    elif os.environ.get("DATABASE_URL"):
        # Production Flutter Web is served by this Flask application, so it
        # does not need cross-origin API access. Require explicit origins for
        # any separately hosted web client.
        cors_origins = []
    else:
        cors_origins = "*"

    CORS(app, resources={r"/api/*": {"origins": cors_origins}})

    with app.app_context():
        from app import models  # noqa: F401  (register models for migrations)

        # The legacy auth blueprint is intentionally not registered because the
        # classic staff website was retired. Register Flask-Login's loader here
        # nonetheless: public invoice/tracking pages can touch lazy ORM relations,
        # and Flask-Login raises if a session contains a user id but has no loader.
        @login_manager.user_loader
        def load_session_user(user_id):
            from app.models import User
            try:
                return db.session.get(User, int(user_id))
            except (TypeError, ValueError):
                return None

        # The Flutter Web/Android clients are now the only supported staff UI.
        # The former Flask/Jinja "classic" website and Flask-Admin surface are
        # intentionally no longer registered. Their modules remain in the
        # repository temporarily so this retirement is reversible without
        # touching the API/data layer.
        from app.api import api_bp
        from app.api_notifications import notifications_bp
        # Import catalog models before migrations/create_all inspect metadata.
        from app import catalog_models  # noqa: F401
        from app.catalog_api import catalog_bp
        from app.catalog_pdf_api import catalog_pdf_bp
        app.register_blueprint(api_bp)
        app.register_blueprint(notifications_bp)
        app.register_blueprint(catalog_bp)
        app.register_blueprint(catalog_pdf_bp)

        from app.receipts import receipts_bp
        app.register_blueprint(receipts_bp)

        from app.webapp import webapp_bp
        app.register_blueprint(webapp_bp)

        from app.verify import verify_bp
        app.register_blueprint(verify_bp)

        register_cli(app)

    @app.errorhandler(HTTPException)
    def handle_http_error(error):
        """Return JSON errors for API clients while keeping staff pages HTML."""
        if request.path.startswith("/api/"):
            api_error_names = {
                400: "Bad request.",
                401: "Unauthorized.",
                403: "Forbidden.",
                404: "Not found.",
                405: "Method not allowed.",
                409: "Conflict.",
                413: "Request is too large.",
                415: "Unsupported media type.",
                429: "Too many requests.",
            }
            return jsonify({
                "error": api_error_names.get(error.code, error.name),
                "message": error.description,
                "request_id": getattr(g, "request_id", "unknown"),
            }), error.code
        return error

    @app.errorhandler(DataError)
    def handle_api_data_error(error):
        """Translate invalid/out-of-range persisted values into a client error."""
        if request.path.startswith("/api/"):
            try:
                db.session.rollback()
            except Exception:
                current_app.logger.exception("API data-error rollback failed request_id=%s", getattr(g, "request_id", "unknown"))
            current_app.logger.warning(
                "API data constraint rejected request_id=%s",
                getattr(g, "request_id", "unknown"),
                exc_info=True,
            )
            return jsonify({
                "error": "One or more values exceed the supported limits.",
                "message": "Check amounts, quantities, dimensions and text lengths.",
                "request_id": getattr(g, "request_id", "unknown"),
            }), 400
        current_app.logger.exception("Database data error request_id=%s", getattr(g, "request_id", "unknown"))
        return make_response("Internal Server Error", 500)

    @app.errorhandler(IntegrityError)
    def handle_api_integrity_error(error):
        """Return a conflict for database uniqueness and relationship races."""
        if request.path.startswith("/api/"):
            try:
                db.session.rollback()
            except Exception:
                current_app.logger.exception("API integrity-error rollback failed request_id=%s", getattr(g, "request_id", "unknown"))
            current_app.logger.warning(
                "API integrity conflict request_id=%s",
                getattr(g, "request_id", "unknown"),
                exc_info=True,
            )
            return jsonify({
                "error": "This change conflicts with existing records.",
                "message": "Refresh the record and try again.",
                "request_id": getattr(g, "request_id", "unknown"),
            }), 409
        current_app.logger.exception("Database integrity error request_id=%s", getattr(g, "request_id", "unknown"))
        return make_response("Internal Server Error", 500)

    @app.errorhandler(OperationalError)
    def handle_api_database_unavailable(error):
        """Report transient database failures as service unavailable."""
        if request.path.startswith("/api/"):
            try:
                db.session.rollback()
            except Exception:
                current_app.logger.exception("API database-error rollback failed request_id=%s", getattr(g, "request_id", "unknown"))
            current_app.logger.exception(
                "API database unavailable request_id=%s",
                getattr(g, "request_id", "unknown"),
            )
            response = jsonify({
                "error": "Database temporarily unavailable.",
                "message": "Please retry this request shortly.",
                "request_id": getattr(g, "request_id", "unknown"),
            })
            response.headers["Retry-After"] = "5"
            return response, 503
        current_app.logger.exception("Database unavailable request_id=%s", getattr(g, "request_id", "unknown"))
        return make_response("Internal Server Error", 500)

    @app.errorhandler(Exception)
    def handle_unexpected_error(error):
        """Return a safe JSON 500 for APIs and a simple HTML 500 for staff pages."""
        if request.path.startswith("/api/"):
            current_app.logger.exception(
                "Unhandled application exception request_id=%s",
                getattr(g, "request_id", "unknown"),
            )
            try:
                db.session.rollback()
            except Exception:
                current_app.logger.exception("API error rollback failed request_id=%s", getattr(g, "request_id", "unknown"))
            return jsonify({
                "error": "Internal server error.",
                "message": "The server could not complete this request.",
                "request_id": getattr(g, "request_id", "unknown"),
            }), 500
        current_app.logger.exception("Unhandled browser exception request_id=%s", getattr(g, "request_id", "unknown"))
        return make_response("Internal Server Error", 500)

    @app.route("/")
    def root():
        """Send staff to the supported Flutter Web application."""
        return redirect(url_for("webapp.serve_webapp"))


    @app.route("/classic")
    def retired_classic():
        """Keep old bookmarks useful without reviving the retired UI."""
        return redirect(url_for("webapp.serve_webapp"), code=301)


    @app.route("/robots.txt")
    def robots_txt():
        """Keep the private staff application out of search indexes."""
        from flask import Response
        return Response("User-agent: *\nDisallow: /\n", mimetype="text/plain")


    @app.route("/healthz")
    def healthz():
        """Render health probe: report healthy only when the DB is reachable."""
        try:
            db.session.execute(sa_text("SELECT 1"))
            db.session.rollback()
            return {"status": "ok", "database": "ok"}, 200
        except Exception:
            db.session.rollback()
            app.logger.exception("Health check database probe failed")
            return {"status": "degraded", "database": "unavailable"}, 503


    return app


def register_cli(app):
    @app.cli.command("seed-admin")
    @click.option(
        "--reset",
        is_flag=True,
        help="Reset the existing configured admin password and invalidate its sessions.",
    )
    def seed_admin(reset=False):
        """Create the configured admin if missing; only reset it when explicitly requested."""
        from werkzeug.security import generate_password_hash
        from app.models import User

        username = app.config["ADMIN_USERNAME"]
        password = app.config["ADMIN_PASSWORD"]

        user = User.query.filter_by(username=username).first()
        if user:
            if reset:
                user.password_hash = generate_password_hash(password)
                user.api_token = None
                user.api_last_activity_at = None
                user.biometric_credential_hash = None
                print(f"Reset password for existing admin user '{username}'.")
            else:
                print(f"Admin user '{username}' already exists; leaving its password unchanged.")
        else:
            is_first_ever = User.query.count() == 0
            user = User(
                username=username,
                password_hash=generate_password_hash(password),
                role=User.ROLE_ADMIN,
                is_primary_admin=is_first_ever,
            )
            db.session.add(user)
            print(f"Created admin user '{username}'.")

        db.session.commit()

    @app.cli.command("chat-cleanup")
    def chat_cleanup():
        """Delete stored chat photo bytes older than 30 days."""
        from app.api import _chat_cleanup_expired_photos

        before = __import__("app.models", fromlist=["ChatMessage"]).ChatMessage.query.filter(
            __import__("app.models", fromlist=["ChatMessage"]).ChatMessage.attachment_data.isnot(None),
            __import__("app.models", fromlist=["ChatMessage"]).ChatMessage.attachment_created_at < (
                __import__("datetime", fromlist=["datetime"]).datetime.utcnow()
                - __import__("datetime", fromlist=["timedelta"]).timedelta(days=30)
            ),
        ).count()
        _chat_cleanup_expired_photos()
        print(f"Removed stored bytes from {before} expired chat photo(s).")

    @app.cli.command("api-token")
    def api_token():
        """Rotate and print a fresh mobile API token for the configured admin."""
        import hashlib
        import secrets
        from app.models import User

        username = app.config["ADMIN_USERNAME"]
        user = User.query.filter_by(username=username).first()
        if not user:
            print(f"No user '{username}' found — run `flask seed-admin` first.")
            return

        raw_token = secrets.token_hex(32)
        user.api_token = hashlib.sha256(raw_token.encode("utf-8")).hexdigest()
        user.api_last_activity_at = None
        user.biometric_credential_hash = None
        db.session.commit()
        print(f"API token for '{username}': {raw_token}")

