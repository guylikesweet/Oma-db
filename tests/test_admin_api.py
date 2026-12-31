import hashlib
import json
from datetime import datetime

import pytest

from app import create_app, db
from app.models import AuditLog, User


class AdminApiTestConfig:
    SECRET_KEY = "milestone3-admin-api-test"
    SQLALCHEMY_DATABASE_URI = "sqlite:///:memory:"
    SQLALCHEMY_TRACK_MODIFICATIONS = False
    SESSION_COOKIE_SECURE = False
    TESTING = True
    PROPAGATE_EXCEPTIONS = False


@pytest.fixture()
def api_app():
    app = create_app(AdminApiTestConfig)
    with app.app_context():
        db.create_all()
        admin = User(
            username="owner",
            password_hash="test-hash",
            role=User.ROLE_ADMIN,
            is_primary_admin=True,
            api_token=hashlib.sha256(b"admin-test-token").hexdigest(),
        )
        staff = User(
            username="worker",
            password_hash="test-hash",
            role=User.ROLE_STAFF,
            api_token=hashlib.sha256(b"staff-test-token").hexdigest(),
        )
        system = User(
            username="Annie",
            password_hash="not-a-login",
            role=User.ROLE_STAFF,
            is_system=True,
        )
        db.session.add_all([admin, staff, system])
        db.session.commit()
    yield app
    with app.app_context():
        db.session.remove()
        db.drop_all()


def _auth(token):
    return {"Authorization": f"Bearer {token}"}


def test_user_directory_is_admin_only_at_the_api_boundary(api_app):
    client = api_app.test_client()

    staff_response = client.get("/api/v1/users", headers=_auth("staff-test-token"))
    assert staff_response.status_code == 403
    assert staff_response.get_json()["error"] == "That action is restricted to admins."

    admin_response = client.get("/api/v1/users", headers=_auth("admin-test-token"))
    assert admin_response.status_code == 200
    users = admin_response.get_json()
    assert [row["username"] for row in users] == ["owner", "worker"]
    assert all(row["username"] != "Annie" for row in users)


def test_audit_log_supports_admin_search_and_inclusive_date_filters(api_app):
    with api_app.app_context():
        db.session.add_all([
            AuditLog(
                username="worker",
                action="sale.create",
                target_type="sale",
                target_id="101",
                outcome="success",
                details_json=json.dumps({"customer": "Ada"}),
                created_at=datetime(2026, 12, 1, 10, 0, 0),
            ),
            AuditLog(
                username="owner",
                action="settings.update",
                target_type="app_settings",
                target_id="1",
                outcome="success",
                details_json=json.dumps({"changed": "bank"}),
                created_at=datetime(2026, 12, 2, 10, 0, 0),
            ),
        ])
        db.session.commit()

    response = api_app.test_client().get(
        "/api/v1/audit?search=Ada&since=2026-12-01&until=2026-12-01",
        headers=_auth("admin-test-token"),
    )
    assert response.status_code == 200
    rows = response.get_json()
    assert len(rows) == 1
    assert rows[0]["action"] == "sale.create"
    assert rows[0]["target_id"] == "101"


def test_audit_log_filters_and_pagination_are_stable(api_app):
    with api_app.app_context():
        db.session.add_all([
            AuditLog(username="worker", action="sale.create", target_type="sale",
                     target_id="1", outcome="success", created_at=datetime(2026, 12, 1)),
            AuditLog(username="worker", action="sale.void", target_type="sale",
                     target_id="2", outcome="success", created_at=datetime(2026, 12, 2)),
            AuditLog(username="owner", action="settings.update", target_type="app_settings",
                     target_id="1", outcome="failure", created_at=datetime(2026, 12, 3)),
        ])
        db.session.commit()

    client = api_app.test_client()
    response = client.get(
        "/api/v1/audit?username=worker&target_type=sale&limit=1&offset=1",
        headers=_auth("admin-test-token"),
    )
    assert response.status_code == 200
    rows = response.get_json()
    assert len(rows) == 1
    assert rows[0]["action"] == "sale.create"

    staff_response = client.get("/api/v1/audit", headers=_auth("staff-test-token"))
    assert staff_response.status_code == 403


@pytest.mark.parametrize("query", [
    "?since=not-a-date",
    "?until=2026-02-30",
    "?limit=not-a-number",
    "?offset=-1",
])
def test_audit_log_rejects_invalid_filters_and_pagination(api_app, query):
    response = api_app.test_client().get(
        f"/api/v1/audit{query}",
        headers=_auth("admin-test-token"),
    )
    assert response.status_code == 400



def test_audit_history_is_append_only_through_the_orm(api_app):
    with api_app.app_context():
        row = AuditLog(
            username="worker",
            action="sale.create",
            target_type="sale",
            target_id="101",
            outcome="success",
        )
        db.session.add(row)
        db.session.commit()

        row.action = "sale.delete"
        with pytest.raises(ValueError, match="append-only"):
            db.session.commit()
        db.session.rollback()

        row = AuditLog.query.filter_by(target_id="101").one()
        db.session.delete(row)
        with pytest.raises(ValueError, match="cannot be deleted"):
            db.session.commit()
        db.session.rollback()


def test_audit_actor_foreign_key_can_be_cleared_without_rewriting_history(api_app):
    with api_app.app_context():
        row = AuditLog(
            user_id=2,
            username="worker",
            action="user.security_event",
            target_type="user",
            target_id="2",
            outcome="success",
        )
        db.session.add(row)
        db.session.commit()

        row.user_id = None
        db.session.commit()
        assert row.username == "worker"
        assert row.action == "user.security_event"
        assert row.target_id == "2"



def test_profit_allocation_period_is_admin_only(api_app):
    client = api_app.test_client()

    staff_response = client.get(
        "/api/v1/admin/profit-allocations/2026-12",
        headers=_auth("staff-test-token"),
    )
    assert staff_response.status_code == 403

    admin_response = client.get(
        "/api/v1/admin/profit-allocations/2026-12",
        headers=_auth("admin-test-token"),
    )
    assert admin_response.status_code == 200
    assert admin_response.get_json()["totals"]["eligible_profit"] == 0


@pytest.mark.parametrize("path,payload,field", [
    ("/api/v1/monthly-shipping-rates", {"rate_per_cbm": 600000}, "rate_per_cbm"),
    ("/api/v1/monthly-air-rates", {"rate_type": "normal", "rate_per_kg": 3000}, "rate_per_kg"),
])
def test_monthly_rate_endpoints_reject_negative_nonfinite_and_overflow_values(api_app, path, payload, field):
    client = api_app.test_client()
    created = client.post(
        path, headers=_auth("admin-test-token"),
        json={"operation_id": "valid-monthly-rate-create", **payload},
    )
    assert created.status_code in (200, 201), created.get_json()
    rate_id = created.get_json()["id"]
    original = created.get_json()[field]

    invalid_values = [-1, "NaN", "Infinity", "10000000000.00", "1.234"]
    for index, invalid in enumerate(invalid_values):
        response = client.patch(
            f"{path}/{rate_id}",
            headers=_auth("admin-test-token"),
            json={"operation_id": f"invalid-rate-update-{index:02d}", field: invalid},
        )
        assert response.status_code == 400, (invalid, response.status_code, response.get_json())

    if field == "rate_per_cbm":
        readback = client.get(path, headers=_auth("admin-test-token"))
        saved = next(row for row in readback.get_json() if row["id"] == rate_id)
        assert saved[field] == original
    else:
        readback = client.get(path, headers=_auth("admin-test-token"))
        saved = next(row for row in readback.get_json() if row["id"] == rate_id)
        assert saved[field] == original


def test_registered_api_get_routes_never_leak_unhandled_500_responses(api_app):
    """Smoke every registered API GET route against an empty, migrated test DB."""
    import re

    client = api_app.test_client()
    routes = set()
    for rule in api_app.url_map.iter_rules():
        if not rule.rule.startswith("/api/") or "GET" not in rule.methods:
            continue
        path = re.sub(
            r"<(?:(?:int|float|string|path|uuid):)?([^>]+)>",
            lambda match: "2147483647" if "int:" in match.group(0) else "audit-smoke",
            rule.rule,
        )
        routes.add(path)

    assert len(routes) >= 50, f"API route discovery unexpectedly found only {len(routes)} GET routes."
    failures = []
    for path in sorted(routes):
        response = client.get(path, headers=_auth("admin-test-token"))
        if response.status_code >= 500:
            failures.append((path, response.status_code, response.get_data(as_text=True)[:500]))

    assert not failures, f"API GET routes returned unhandled server errors: {failures}"

    # Every API mutation must reject a JSON array before endpoint code assumes
    # a mapping. Exercise every registered write method, not only selected routes.
    write_routes = set()
    for rule in api_app.url_map.iter_rules():
        if not rule.rule.startswith("/api/"):
            continue
        path = re.sub(
            r"<(?:(?:int|float|string|path|uuid):)?([^>]+)>",
            lambda match: "2147483647" if "int:" in match.group(0) else "audit-smoke",
            rule.rule,
        )
        for method in rule.methods.intersection({"POST", "PUT", "PATCH", "DELETE"}):
            write_routes.add((method, path))

    assert len(write_routes) >= 40, (
        f"API route discovery unexpectedly found only {len(write_routes)} write routes."
    )
    malformed_failures = []
    for method, path in sorted(write_routes):
        response = client.open(
            path, method=method, headers=_auth("admin-test-token"),
            json=["malformed", "top-level", "array"],
        )
        if response.status_code != 400:
            malformed_failures.append(
                (method, path, response.status_code, response.get_data(as_text=True)[:300])
            )

    assert not malformed_failures, (
        "API write routes did not consistently reject malformed JSON objects: "
        f"{malformed_failures}"
    )


def test_courier_rate_api_rejects_invalid_amounts_and_state_names(api_app):
    client = api_app.test_client()
    created = client.post(
        "/api/v1/courier-rates",
        headers=_auth("admin-test-token"),
        json={"operation_id": "courier-rate-create-01", "state": "Lagos", "rate_per_cbm": 550000},
    )
    assert created.status_code == 201, created.get_json()
    rate_id = created.get_json()["id"]

    for index, invalid in enumerate([-1, "NaN", "Infinity", "10000000000.00", "1.234"]):
        response = client.patch(
            f"/api/v1/courier-rates/{rate_id}",
            headers=_auth("admin-test-token"),
            json={"operation_id": f"courier-rate-invalid-{index:02d}", "rate_per_cbm": invalid},
        )
        assert response.status_code == 400, (invalid, response.status_code, response.get_json())

    for index, invalid_state in enumerate(["", "x" * 101]):
        response = client.patch(
            f"/api/v1/courier-rates/{rate_id}",
            headers=_auth("admin-test-token"),
            json={"operation_id": f"courier-state-invalid-{index:02d}", "state": invalid_state},
        )
        assert response.status_code == 400, (invalid_state, response.status_code, response.get_json())

    readback = client.get("/api/v1/courier-rates", headers=_auth("admin-test-token"))
    saved = next(row for row in readback.get_json() if row["id"] == rate_id)
    assert saved["state"] == "Lagos"
    assert saved["rate_per_cbm"] == 550000.0


@pytest.mark.parametrize(
    ("field", "value"),
    [
        ("cost", "NaN"),
        ("supplier_cost", "Infinity"),
        ("selling_price", "1e9999"),
        ("actual_weight_kg", "10000000.000"),
        ("length_cm", "10000.00"),
        ("markup_percent", "-0.01"),
        ("stock", "1.5"),
    ],
)
def test_product_create_rejects_invalid_numeric_values(api_app, field, value):
    response = api_app.test_client().post(
        "/api/v1/products",
        headers=_auth("admin-test-token"),
        json={"name": "Invalid product payload", "sku": f"INVALID-{field}", field: value},
    )
    assert response.status_code == 400, response.get_json()


def test_product_update_rejects_nonfinite_and_out_of_range_numeric_values(api_app):
    client = api_app.test_client()
    created = client.post(
        "/api/v1/products",
        headers=_auth("admin-test-token"),
        json={"name": "Validated product", "sku": "VALIDATED-PRODUCT"},
    )
    assert created.status_code == 201, created.get_json()
    product_id = created.get_json()["id"]
    for field, value in (
        ("cost", "NaN"),
        ("actual_weight_kg", "Infinity"),
        ("length_cm", "10000.00"),
        ("target_margin_percent", "100"),
        ("selling_price", "1.001"),
    ):
        response = client.patch(
            f"/api/v1/products/{product_id}",
            headers=_auth("admin-test-token"),
            json={field: value},
        )
        assert response.status_code == 400, (field, response.get_json())

    expensive = client.post(
        "/api/v1/products",
        headers=_auth("admin-test-token"),
        json={"name": "High cost product", "sku": "HIGH-COST-PRODUCT", "cost": "9999999999.99"},
    )
    assert expensive.status_code == 201, expensive.get_json()
    overflow_price = client.patch(
        f"/api/v1/products/{expensive.get_json()['id']}",
        headers=_auth("admin-test-token"),
        json={"target_margin_percent": "99.99"},
    )
    assert overflow_price.status_code == 400, overflow_price.get_json()


@pytest.mark.parametrize(
    "raw_value",
    ["NaN", "Infinity", "-Infinity", "-0.01", "100000000.00", "1.001", "1e9999"],
)
def test_delivery_decimal_validation_rejects_nonfinite_overflow_and_excess_precision(raw_value):
    from app.api import _validated_api_decimal
    from decimal import Decimal

    with pytest.raises(ValueError):
        _validated_api_decimal(
            raw_value, "Route distance",
            minimum=Decimal("0.01"),
            maximum=Decimal("99999999.99"),
            decimal_places=2,
        )


def test_delivery_decimal_validation_accepts_supported_values():
    from app.api import _validated_api_decimal
    from decimal import Decimal

    assert _validated_api_decimal(
        "12.50", "Route distance",
        minimum=Decimal("0.01"),
        maximum=Decimal("99999999.99"),
        decimal_places=2,
    ) == Decimal("12.50")


def test_logistics_rate_and_quote_endpoints_reject_nonfinite_and_out_of_range_values(api_app):
    from app.models import LogisticsCompany, LogisticsCompanyRate

    with api_app.app_context():
        company = LogisticsCompany(name="Audit Courier")
        db.session.add(company)
        db.session.flush()
        db.session.add(LogisticsCompanyRate(
            company_id=company.id,
            route_type="both",
            min_weight_kg=0,
            max_weight_kg=None,
            base_fee=1000,
            price_per_kg=200,
            volumetric_divisor=5000,
        ))
        db.session.commit()
        company_id = company.id

    client = api_app.test_client()
    valid = {
        "route_type": "both",
        "min_weight_kg": 0,
        "base_fee": 1000,
        "price_per_kg": 200,
        "volumetric_divisor": 5000,
    }
    invalid_rates = [
        ("min_weight_kg", "NaN"),
        ("max_weight_kg", "Infinity"),
        ("base_fee", "10000000000.00"),
        ("price_per_kg", "1.234"),
        ("volumetric_divisor", "0.003"),
    ]
    for index, (field, invalid) in enumerate(invalid_rates):
        response = client.post(
            f"/api/v1/logistics-companies/{company_id}/rates",
            headers=_auth("admin-test-token"),
            json={**valid, field: invalid},
        )
        assert response.status_code == 400, (field, invalid, response.status_code, response.get_json())

    invalid_quotes = [
        {"weight_kg": "Infinity", "length_cm": 10, "width_cm": 10, "height_cm": 10},
        {"weight_kg": 1, "length_cm": "NaN", "width_cm": 10, "height_cm": 10},
        {"weight_kg": 1, "length_cm": 10, "width_cm": 10, "height_cm": "100000000.00"},
    ]
    for payload in invalid_quotes:
        response = client.post(
            f"/api/v1/logistics-companies/{company_id}/quote",
            headers=_auth("admin-test-token"),
            json={"route_type": "interstate", **payload},
        )
        assert response.status_code == 400, (payload, response.status_code, response.get_json())

    overflow_quote = client.post(
        f"/api/v1/logistics-companies/{company_id}/quote",
        headers=_auth("admin-test-token"),
        json={
            "route_type": "interstate", "weight_kg": "1",
            "length_cm": "10000", "width_cm": "10000", "height_cm": "10000",
        },
    )
    assert overflow_quote.status_code == 400, overflow_quote.get_json()

    with api_app.app_context():
        assert LogisticsCompanyRate.query.filter_by(company_id=company_id).count() == 1
