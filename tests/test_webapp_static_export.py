from pathlib import Path

import app.webapp as webapp_module
from app import create_app


def test_service_root_redirects_to_staff_web_app():
    app = create_app()
    with app.test_client() as client:
        response = client.get("/", follow_redirects=False)
        assert response.status_code == 302
        assert response.headers["Location"].endswith("/webapp/")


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

def test_flutter_stable_bundle_files_are_revalidated_after_deploy(tmp_path, monkeypatch):
    for filename in (
        "flutter.js",
        "flutter_bootstrap.js",
        "flutter_service_worker.js",
        "main.dart.js",
        "version.json",
        "manifest.json",
    ):
        (tmp_path / filename).write_text("test asset", encoding="utf-8")

    (tmp_path / "assets").mkdir()
    (tmp_path / "assets" / "logo.png").write_bytes(b"image")
    monkeypatch.setattr(webapp_module, "_USE_NEXT_WEB", False)
    monkeypatch.setattr(webapp_module, "WEBAPP_DIR", str(tmp_path))

    app = create_app()
    with app.test_client() as client:
        for filename in (
            "flutter.js",
            "flutter_bootstrap.js",
            "flutter_service_worker.js",
            "main.dart.js",
            "version.json",
            "manifest.json",
        ):
            response = client.get(f"/webapp/{filename}")
            assert response.status_code == 200
            assert response.headers["Cache-Control"] == "no-cache"

        image = client.get("/webapp/assets/logo.png")
        assert image.status_code == 200
        assert image.headers["Cache-Control"] == "no-cache"

        missing_asset = client.get("/webapp/assets/missing-image.png")
        assert missing_asset.status_code == 404
        assert missing_asset.headers["Cache-Control"] == "no-store"
        missing_script = client.get("/webapp/missing-script.js")
        assert missing_script.status_code == 404
        assert missing_script.headers["Cache-Control"] == "no-store"



def test_flutter_and_classic_web_entrypoints_are_mobile_renderable():
    root = Path(__file__).resolve().parents[1]
    flutter_entries = (
        root / "mobile" / "web" / "index.html",
        root / "app" / "static" / "webapp" / "index.html",
    )
    for entry in flutter_entries:
        html = entry.read_text(encoding="utf-8")
        assert 'name="viewport"' in html
        assert "width=device-width" in html
        assert 'id="oma-first-paint-loader"' in html
        assert "flutter-first-frame" in html
    optional_404 = root / "app" / "static" / "webapp" / "404.html"
    if optional_404.exists():
        assert 'name="viewport"' in optional_404.read_text(encoding="utf-8")

    classic_base = (root / "app" / "templates" / "base_standalone.html").read_text(encoding="utf-8")
    assert 'name="viewport"' in classic_base
    assert "DOMContentLoaded" in classic_base
    assert "setTimeout(hideLoader" in classic_base

    classic_home = (root / "app" / "templates" / "home.html").read_text(encoding="utf-8")
    assert 'name="viewport"' in classic_home
    assert classic_home.lower().rfind("</style>") < classic_home.lower().rfind("</html>")
    assert classic_home.lower().find("</html>") > 0
