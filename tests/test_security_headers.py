from app import create_app


def test_permissions_policy_allows_same_origin_microphone():
    app = create_app()
    with app.test_client() as client:
        response = client.get("/healthz")
        policy = response.headers.get("Permissions-Policy", "")
        assert "microphone=(self)" in policy
        assert "microphone=()" not in policy



def test_staff_app_responses_disallow_framing_and_legacy_cross_domain_policy():
    app = create_app()
    with app.test_client() as client:
        response = client.get("/healthz")
        assert response.headers.get("X-Frame-Options") == "DENY"
        assert response.headers.get("X-Permitted-Cross-Domain-Policies") == "none"
        assert response.headers.get("X-Content-Type-Options") == "nosniff"


def test_next_web_workspace_has_restrictive_content_security_policy():
    app = create_app()
    with app.test_client() as client:
        response = client.get("/webapp/")
        policy = response.headers.get("Content-Security-Policy", "")
        assert "default-src 'self'" in policy
        assert "object-src 'none'" in policy
        assert "frame-ancestors 'none'" in policy
        assert "form-action 'self'" in policy
        assert "connect-src 'self'" in policy
        assert "https://www.gstatic.com" in policy
        assert "unsafe-eval" not in policy


def test_https_responses_enable_hsts():
    app = create_app()
    with app.test_client() as client:
        response = client.get("/healthz", base_url="https://oma-db-m2-staging-2kjz.onrender.com")
        assert response.headers.get("Strict-Transport-Security") == "max-age=31536000; includeSubDomains"


def test_staging_cors_allows_only_the_configured_workspace_origin(monkeypatch):
    origin = "https://oma-db-m2-staging-2kjz.onrender.com"
    monkeypatch.setenv("OMA_CORS_ORIGINS", origin)
    app = create_app()
    with app.test_client() as client:
        allowed = client.options(
            "/api/v1/auth/me",
            headers={"Origin": origin, "Access-Control-Request-Method": "GET"},
        )
        denied = client.options(
            "/api/v1/auth/me",
            headers={"Origin": "https://untrusted.example", "Access-Control-Request-Method": "GET"},
        )
        assert allowed.headers.get("Access-Control-Allow-Origin") == origin
        assert denied.headers.get("Access-Control-Allow-Origin") is None
