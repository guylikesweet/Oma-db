from app import create_app


class TestConfig:
    SECRET_KEY = "test-secret"
    SQLALCHEMY_DATABASE_URI = "sqlite:///:memory:"
    SQLALCHEMY_TRACK_MODIFICATIONS = False
    SESSION_COOKIE_SECURE = False
    TESTING = True
    PROPAGATE_EXCEPTIONS = False


def make_app():
    app = create_app(TestConfig)

    @app.route("/api/test-error")
    def api_test_error():
        raise RuntimeError("boom")

    @app.route("/classic-test-error")
    def classic_test_error():
        raise RuntimeError("boom")

    return app


def test_unknown_api_route_returns_json_request_id():
    client = make_app().test_client()
    response = client.get("/api/v1/does-not-exist")

    assert response.status_code == 404
    assert response.is_json
    payload = response.get_json()
    assert payload["error"] == "Not found."
    assert payload["request_id"]
    timing = response.headers.get("Server-Timing", "")
    assert timing.startswith("app;dur=")
    assert float(timing.partition("=")[2]) >= 0


def test_api_wrong_method_returns_json_request_id():
    client = make_app().test_client()
    response = client.get("/api/v1/auth/login")

    assert response.status_code == 405
    assert response.is_json
    payload = response.get_json()
    assert payload["error"] == "Method not allowed."
    assert payload["request_id"]


def test_api_internal_error_returns_json_request_id():
    client = make_app().test_client()
    response = client.get("/api/test-error")

    assert response.status_code == 500
    assert response.is_json
    payload = response.get_json()
    assert payload["error"] == "Internal server error."
    assert payload["request_id"]


def test_non_api_internal_error_keeps_html_response():
    client = make_app().test_client()
    response = client.get("/classic-test-error")

    assert response.status_code == 500
    assert not response.is_json
    assert b"Internal Server Error" in response.data


def test_api_rejects_non_object_json_as_client_error_not_internal_error():
    client = make_app().test_client()

    for body in ([1, 2, 3], "not-an-object", 42):
        response = client.post("/api/v1/auth/login", json=body)
        assert response.status_code == 400
        assert response.is_json
        payload = response.get_json()
        assert payload["error"] == "A JSON object is required."
        assert payload["request_id"]


def test_api_rejects_malformed_json_body_as_client_error_not_internal_error():
    client = make_app().test_client()
    response = client.post(
        "/api/v1/auth/login",
        data="[",
        content_type="application/json",
    )
    assert response.status_code == 400
    assert response.is_json
    assert response.get_json()["request_id"]


def test_api_database_constraint_errors_are_not_reported_as_internal_server_errors():
    from sqlalchemy.exc import DataError, IntegrityError, OperationalError

    app = make_app()

    @app.route("/api/test-data-error")
    def api_test_data_error():
        raise DataError("statement", {}, ValueError("numeric value out of range"))

    @app.route("/api/test-integrity-error")
    def api_test_integrity_error():
        raise IntegrityError("statement", {}, ValueError("unique constraint"))

    @app.route("/api/test-operational-error")
    def api_test_operational_error():
        raise OperationalError("statement", {}, ValueError("database unavailable"))

    client = app.test_client()
    data_error = client.get("/api/test-data-error")
    assert data_error.status_code == 400
    assert data_error.get_json()["request_id"]

    integrity_error = client.get("/api/test-integrity-error")
    assert integrity_error.status_code == 409
    assert integrity_error.get_json()["request_id"]

    operational_error = client.get("/api/test-operational-error")
    assert operational_error.status_code == 503
    assert operational_error.headers["Retry-After"] == "5"
    assert operational_error.get_json()["request_id"]
