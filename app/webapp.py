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

# Flutter's bootstrap, app bundle, and service worker use stable filenames.
# They must be revalidated after a deploy; a 24-hour browser cache can otherwise
# keep an older JavaScript bundle running against the new API. Next.js chunk
# names are content-hashed and can retain the normal static cache lifetime.
_FLUTTER_REVALIDATE_FILES = {
    "flutter.js",
    "flutter_bootstrap.js",
    "flutter_service_worker.js",
    "main.dart.js",
    "version.json",
    "manifest.json",
    "firebase-messaging-sw.js",
}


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
            if subpath in _FLUTTER_REVALIDATE_FILES or (
                not _USE_NEXT_WEB and subpath.lower().endswith(".js")
            ):
                response.headers["Cache-Control"] = "no-cache"
            else:
                # send_from_directory may already set Cache-Control: no-cache
                # when Flask's SEND_FILE_MAX_AGE_DEFAULT is unset. Override it
                # explicitly for normal assets; setdefault() would preserve that
                # default and defeat the intended cache lifetime.
                response.headers["Cache-Control"] = "public, max-age=86400"
            return response

    response = send_from_directory(WEBAPP_DIR, "index.html")
    response.headers["Cache-Control"] = "no-cache"
    return response
