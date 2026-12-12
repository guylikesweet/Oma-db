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
