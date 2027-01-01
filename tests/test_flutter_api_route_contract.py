"""Keep Flutter's declared API calls aligned with registered Flask routes."""
import re

from app import create_app


class RouteContractConfig:
    TESTING = True
    SECRET_KEY = "route-contract-test"
    SQLALCHEMY_DATABASE_URI = "sqlite://"
    SQLALCHEMY_TRACK_MODIFICATIONS = False
    WTF_CSRF_ENABLED = False
    RATELIMIT_ENABLED = False


def test_every_flutter_map_and_list_call_has_a_registered_backend_route():
    app = create_app(RouteContractConfig)
    source_path = app.root_path.rsplit("/", 1)[0] + "/mobile/lib/data/api_client.dart"
    with open(source_path, encoding="utf-8") as source_file:
        source = source_file.read()

    calls = re.findall(
        r"""(?:_map|_list)\(\s*['"]([A-Z]+)['"]\s*,\s*['"]([^'"]+)['"]""",
        source,
    )
    assert len(calls) >= 150, "Flutter API call inventory unexpectedly shrank."

    adapter = app.url_map.bind("localhost")
    missing = []
    for method, client_path in calls:
        concrete_path = re.sub(r"\$[A-Za-z_][A-Za-z0-9_]*", "1", client_path)
        concrete_path = "/api" + concrete_path.rstrip("/")
        try:
            adapter.match(concrete_path, method=method)
        except Exception as exc:
            missing.append(f"{method} {client_path}: {type(exc).__name__}")

    assert not missing, "Flutter API calls without a matching backend route:\n" + "\n".join(missing)
