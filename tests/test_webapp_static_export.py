from pathlib import Path

import app.webapp as webapp_module
from app import create_app


def test_next_static_export_entrypoint_assets_and_deep_links(tmp_path, monkeypatch):
    (tmp_path / "_next" / "static" / "chunks").mkdir(parents=True)
    (tmp_path / "index.html").write_text(
        '<!doctype html><html><head><title>OmaSales Next</title></head><body></body></html>',
        encoding="utf-8",
    )
    (tmp_path / "_next" / "static" / "chunks" / "app.js").write_text(
        "window.omaNextLoaded = true;", encoding="utf-8"
    )
    monkeypatch.setattr(webapp_module, "WEBAPP_DIR", str(tmp_path))

    app = create_app()
    with app.test_client() as client:
        entry = client.get("/webapp/")
        assert entry.status_code == 200
        assert "OmaSales Next" in entry.get_data(as_text=True)
        assert entry.headers["Cache-Control"] == "no-cache"

        asset = client.get("/webapp/_next/static/chunks/app.js")
        assert asset.status_code == 200
        assert "omaNextLoaded" in asset.get_data(as_text=True)

        deep_link = client.get("/webapp/sales/123/")
        assert deep_link.status_code == 200
        assert "OmaSales Next" in deep_link.get_data(as_text=True)


def test_next_static_export_serves_wasm_with_required_mime(tmp_path, monkeypatch):
    tmp_path.mkdir(exist_ok=True)
    (tmp_path / "index.html").write_text("<html></html>", encoding="utf-8")
    (tmp_path / "sqlite3.wasm").write_bytes(b"wasm")
    monkeypatch.setattr(webapp_module, "WEBAPP_DIR", str(tmp_path))

    app = create_app()
    with app.test_client() as client:
        response = client.get("/webapp/sqlite3.wasm")
        assert response.status_code == 200
        assert response.headers["Content-Type"].startswith("application/wasm")
