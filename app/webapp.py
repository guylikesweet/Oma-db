"""Serve the feature-flagged staff web client from a same-origin static export.

The default remains the proven Flutter Web build. Setting
OMA_NEXT_WEB_ENABLED=true selects the React/Next.js static export without
changing the API origin or retiring Flutter; unset/false keeps Flutter active.
Both clients authenticate directly against /api/v1 with bearer tokens.
"""
import os

from flask import Blueprint, abort, send_from_directory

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
            if _USE_NEXT_WEB:
                # Next.js chunk names are content-hashed and safe to cache.
                response.headers["Cache-Control"] = "public, max-age=86400"
            else:
                # Flutter's asset filenames are not all content-hashed. Revalidate
                # every asset after deploy to avoid mixed old/new bundles.
                response.headers["Cache-Control"] = "no-cache"
            return response

        # Only application routes should fall back to index.html. A missing
        # script/wasm/font/image must be a real 404; returning HTML with status
        # 200 makes browsers fail later during bootstrap and leaves a spinner.
        basename = os.path.basename(subpath)
        is_asset_path = subpath.startswith((
            "assets/", "canvaskit/", "icons/", "_next/", "static/",
        ))
        looks_like_asset = "." in basename
        if is_asset_path or looks_like_asset:
            abort(404)

    response = send_from_directory(WEBAPP_DIR, "index.html")
    response.headers["Cache-Control"] = "no-cache"
    return response
