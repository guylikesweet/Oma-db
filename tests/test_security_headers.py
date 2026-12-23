from app import create_app


def test_permissions_policy_allows_same_origin_microphone():
    app = create_app()
    with app.test_client() as client:
        response = client.get("/healthz")
        policy = response.headers.get("Permissions-Policy", "")
        assert "microphone=(self)" in policy
        assert "microphone=()" not in policy


def test_flutter_web_csp_allows_canvas_kit_wasm_runtime():
    app = create_app()
    with app.test_client() as client:
        response = client.get("/webapp/")
        policy = response.headers.get("Content-Security-Policy", "")
        assert response.status_code == 200
        assert "'wasm-unsafe-eval'" in policy
        assert "https://www.gstatic.com" in policy.split("connect-src", 1)[1]
