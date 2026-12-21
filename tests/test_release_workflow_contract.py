from pathlib import Path


def test_signed_android_release_workflow_is_manual_main_only_and_verified():
    repository_root = Path(__file__).resolve().parents[1]
    workflow = (repository_root / ".github/workflows/build-oma-apk.yml").read_text(
        encoding="utf-8"
    )

    assert "\n  workflow_dispatch:\n" in workflow
    assert "\n  push:\n" not in workflow
    assert "if: github.ref == 'refs/heads/main'" in workflow
    assert "ref: main" in workflow
    assert "flutter build apk --release" in workflow
    assert "-name apksigner" in workflow
    assert '"$APKSIGNER" verify --verbose "$APK"' in workflow
