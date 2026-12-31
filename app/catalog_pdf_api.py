"""Saved PDF generation, preview, download and retention for the Oma catalog."""
import hashlib
import io
from datetime import datetime, timedelta, timezone

from flask import Blueprint, g, jsonify, request, send_file
from sqlalchemy import desc
from sqlalchemy.exc import IntegrityError

from app import db
from app.api import require_api_token
from app.access import require_admin_api
from app.catalog_models import ProductCatalog, ProductCatalogPdf
from app.services.catalog_pdf import render_catalog_pdf
from app.services.settings import get_settings

catalog_pdf_bp = Blueprint(@catalog_pdf_bp.before_request
def catalog_pdf_mutations_require_json_objects():
    """Catalog PDF write routes accept object payloads, not top-level arrays/scalars."""
    if request.method in {"POST", "PUT", "PATCH", "DELETE"} and request.is_json:
        payload = request.get_json(silent=True)
        if not isinstance(payload, dict):
            return jsonify({"error": "Request body must be a JSON object."}), 400


"catalog_pdf_api", __name__, url_prefix="/api/v1/catalog")
MAX_RETAINED_PDFS = 10
MAX_PDF_BYTES = 40 * 1024 * 1024


def _catalog():
    catalog = ProductCatalog.query.filter_by(slug="oma-main").first()
    if catalog is None:
        catalog = ProductCatalog(slug="oma-main", name="Oma Product Catalog")
        db.session.add(catalog)
        db.session.flush()
    return catalog


def _validity_snapshot(catalog, settings):
    catalog_updated_at = catalog.updated_at or datetime.utcnow()
    settings_updated_at = settings.updated_at or datetime.utcnow()
    latest_update = max(catalog_updated_at, settings_updated_at)
    valid_as_of = latest_update.replace(tzinfo=timezone.utc).astimezone(
        timezone(timedelta(hours=1))
    ).date()
    return catalog_updated_at, settings_updated_at, valid_as_of


def _pdf_json(row, current_updated_at, current_settings_updated_at):
    return {
        "id": row.id,
        "version": row.version,
        "filename": row.filename,
        "file_size_bytes": row.file_size_bytes,
        "item_count": row.item_count,
        "valid_as_of": row.valid_as_of.isoformat(),
        "generated_at": row.generated_at.isoformat() if row.generated_at else None,
        "is_current": (row.catalog_updated_at == current_updated_at and row.settings_updated_at == current_settings_updated_at),
        "download_url": f"/api/v1/catalog/pdfs/{row.id}/download",
    }


@catalog_pdf_bp.patch("/profile")
@require_api_token
@require_admin_api
def update_catalog_profile():
    payload = request.get_json(silent=True)
    if not isinstance(payload, dict):
        return jsonify({"error": "A valid catalog profile is required."}), 400
    catalog = _catalog()
    fields = {
        "tagline": (240, "Making trading and financing easier."),
        "about_text": (5000, None),
        "contact_email": (180, None),
        "website": (240, None),
    }
    changed = False
    for field, (limit, default) in fields.items():
        if field not in payload:
            continue
        value = str(payload[field] or "").strip()
        if field == "about_text" and not value:
            return jsonify({"error": "Add a short About Oma introduction for the catalog cover."}), 400
        if len(value) > limit:
            return jsonify({"error": f"{field.replace('_', ' ').capitalize()} must be {limit} characters or fewer."}), 400
        if field == "tagline" and not value:
            value = default
        value = value or None
        if getattr(catalog, field) != value:
            setattr(catalog, field, value)
            changed = True
    if changed:
        catalog.updated_at = datetime.utcnow()
        catalog.updated_by_user_id = g.api_user.id
    db.session.commit()
    return jsonify({
        "tagline": catalog.tagline,
        "about_text": catalog.about_text,
        "contact_email": catalog.contact_email or "",
        "website": catalog.website or "",
        "updated_at": catalog.updated_at.isoformat() if catalog.updated_at else None,
    })


@catalog_pdf_bp.get("/pdfs")
@require_api_token
def list_catalog_pdfs():
    catalog = _catalog()
    settings = get_settings()
    current_updated_at, current_settings_updated_at, _ = _validity_snapshot(catalog, settings)
    rows = ProductCatalogPdf.query.filter_by(catalog_id=catalog.id).order_by(
        desc(ProductCatalogPdf.version), desc(ProductCatalogPdf.id)
    ).all()
    return jsonify({
        "retention_limit": MAX_RETAINED_PDFS,
        "count": len(rows),
        "catalog_updated_at": catalog.updated_at.isoformat() if catalog.updated_at else None,
        "pdfs": [_pdf_json(row, current_updated_at, current_settings_updated_at) for row in rows],
    })


@catalog_pdf_bp.post("/pdfs/preview")
@require_api_token
@require_admin_api
def preview_catalog_pdf():
    catalog = _catalog()
    settings = get_settings()
    current_updated_at, current_settings_updated_at, valid_as_of = _validity_snapshot(catalog, settings)
    try:
        data, valid_as_of = render_catalog_pdf(catalog, settings, valid_as_of=valid_as_of)
    except ValueError as exc:
        return jsonify({"error": str(exc)}), 422
    response = send_file(
        io.BytesIO(data), mimetype="application/pdf",
        as_attachment=False, download_name=f"oma-catalog-preview-{valid_as_of.isoformat()}.pdf",
    )
    response.headers["Cache-Control"] = "private, no-store"
    response.headers["X-Catalog-Valid-As-Of"] = valid_as_of.isoformat()
    return response


@catalog_pdf_bp.post("/pdfs")
@require_api_token
@require_admin_api
def generate_catalog_pdf():
    settings = get_settings()
    catalog = ProductCatalog.query.filter_by(slug="oma-main").with_for_update().first()
    if catalog is None:
        catalog = _catalog()
    current_updated_at, current_settings_updated_at, valid_as_of = _validity_snapshot(catalog, settings)
    try:
        data, valid_as_of = render_catalog_pdf(catalog, settings, valid_as_of=valid_as_of)
    except ValueError as exc:
        db.session.rollback()
        return jsonify({"error": str(exc)}), 422
    if len(data) > MAX_PDF_BYTES:
        db.session.rollback()
        return jsonify({"error": "The generated catalog PDF is larger than the 40 MB storage limit. Reduce or optimize product photos."}), 413

    version = max(int(catalog.next_pdf_version or 1), 1)
    catalog.next_pdf_version = version + 1
    now = datetime.utcnow()
    filename = f"OmaBuy-Product-Catalog-v{version:03d}-{valid_as_of.isoformat()}.pdf"
    row = ProductCatalogPdf(
        catalog=catalog, version=version, filename=filename,
        pdf_data=data, file_size_bytes=len(data), item_count=len(catalog.items),
        valid_as_of=valid_as_of, catalog_updated_at=current_updated_at,
        settings_updated_at=current_settings_updated_at,
        sha256=hashlib.sha256(data).hexdigest(),
        generated_at=now, generated_by_user_id=g.api_user.id,
    )
    db.session.add(row)
    try:
        db.session.flush()
        older = ProductCatalogPdf.query.filter_by(catalog_id=catalog.id).order_by(
            desc(ProductCatalogPdf.version), desc(ProductCatalogPdf.id)
        ).offset(MAX_RETAINED_PDFS).all()
        for old in older:
            db.session.delete(old)
        db.session.commit()
    except IntegrityError:
        db.session.rollback()
        return jsonify({"error": "Another catalog PDF was generated at the same time. Refresh the archive and try again."}), 409

    return jsonify({
        "success": True,
        "pdf": _pdf_json(row, current_updated_at, current_settings_updated_at),
        "retention_limit": MAX_RETAINED_PDFS,
        "older_versions_removed": len(older),
    }), 201


@catalog_pdf_bp.get("/pdfs/<int:pdf_id>/download")
@require_api_token
def download_catalog_pdf(pdf_id):
    row = db.session.get(ProductCatalogPdf, pdf_id)
    if row is None:
        return jsonify({"error": "This saved catalog PDF no longer exists. It may have expired from the 10-version archive."}), 404
    response = send_file(
        io.BytesIO(row.pdf_data), mimetype="application/pdf",
        as_attachment=True, download_name=row.filename,
    )
    response.headers["Cache-Control"] = "private, no-store"
    response.headers["ETag"] = row.sha256
    return response


@catalog_pdf_bp.delete("/pdfs/<int:pdf_id>")
@require_api_token
@require_admin_api
def delete_catalog_pdf(pdf_id):
    row = db.session.get(ProductCatalogPdf, pdf_id)
    if row is None:
        return jsonify({"error": "Saved catalog PDF not found."}), 404
    filename = row.filename
    db.session.delete(row)
    db.session.commit()
    return jsonify({"success": True, "deleted_filename": filename})
