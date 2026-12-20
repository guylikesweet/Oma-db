"""Serve the feature-flagged staff web client from a same-origin static export.

The default remains the proven Flutter Web build. Setting
OMA_NEXT_WEB_ENABLED=true selects the React/Next.js static export without
changing the API origin or retiring Flutter; unset/false keeps Flutter active.
Both clients authenticate directly against /api/v1 with bearer tokens.
"""
import os

from flask import Blueprint, send_from_directory

webapp_bp = Blueprint("webapp", __name__)

_STATIC_ROOT = os.path.join(os.path.dirname(__file__), "static")
_USE_NEXT_WEB = os.environ.get("OMA_NEXT_WEB_ENABLED", "").strip().lower() in {"1", "true", "yes"}
WEBAPP_DIR = os.path.join(_STATIC_ROOT, "next-web" if _USE_NEXT_WEB else "webapp")


@webapp_bp.route("/firebase-messaging-sw.js")
def serve_firebase_messaging_worker():
    response = send_from_directory(WEBAPP_DIR, "firebase-messaging-sw.js")
    response.headers["Cache-Control"] = "no-cache"
    return response


@webapp_bp.route("/webapp/")
@webapp_bp.route("/webapp/<path:subpath>")
def serve_webapp(subpath=""):
    if subpath:
        candidate = os.path.join(WEBAPP_DIR, subpath)
        if os.path.isfile(candidate):
            response = send_from_directory(WEBAPP_DIR, subpath)
            if subpath.lower().endswith(".wasm"):
                response.headers["Content-Type"] = "application/wasm"
            if subpath == "firebase-messaging-sw.js":
                response.headers["Cache-Control"] = "no-cache"
            else:
                response.headers.setdefault("Cache-Control", "public, max-age=86400")
            return response

    response = send_from_directory(WEBAPP_DIR, "index.html")
    response.headers["Cache-Control"] = "no-cache"
    return response
