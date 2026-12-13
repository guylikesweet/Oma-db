from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
release = (ROOT / ".github/workflows/build-oma-native-apk.yml").read_text()
validation = (ROOT / ".github/workflows/native-android-validation.yml").read_text()
gradle = (ROOT / "native-android/androidApp/build.gradle.kts").read_text()
main_activity = (ROOT / "native-android/androidApp/src/main/java/com/omagroup/salesapp/preview/MainActivity.kt").read_text()
customers = (ROOT / "native-android/androidApp/src/main/java/com/omagroup/salesapp/preview/CustomersPage.kt").read_text()
api = (ROOT / "native-android/androidApp/src/main/java/com/omagroup/salesapp/preview/NativeApi.kt").read_text()

def require(condition: bool, message: str) -> None:
    if not condition:
        print(f"::error::{message}")
        sys.exit(1)

require(re.search(r"(?m)^on:\s*\n\s+workflow_dispatch:", release) is not None,
        "Native release workflow must remain manual-only (workflow_dispatch).")
for event in ("push", "pull_request", "schedule", "workflow_call"):
    require(re.search(rf"(?m)^\s+{event}:\s*$", release) is None,
            f"Native release workflow must not enable automatic {event} builds.")
require("ref: native-android-migration" in release,
        "Native release workflow must check out only native-android-migration.")
require("com.omagroup.salesapp.native" in gradle,
        "Native application ID must remain separate from Flutter.")
require('applicationId = "com.omagroup.salesapp"' not in gradle,
        "Native application must never reuse the Flutter application ID.")
require(re.search(r"(?m)^\s*minSdk\s*=\s*34\s*$", gradle) is not None,
        "Native application minimum SDK must remain Android 14 / API 34.")
require("assembleRelease" not in validation and "assembleDebug" not in validation,
        "PR validation must not package an APK.")
require("connectedAndroidTest" not in validation and "installDebug" not in validation,
        "PR validation must not launch or install on a device/emulator.")
require("Page.CUSTOMERS -> CustomersPage(api, ::runTask)" in main_activity,
        "Customer directory must remain reachable from primary native navigation.")
require("api.allSales()" in customers and "customer_phone" in customers,
        "Customer directory must use server sales and phone-based customer grouping.")
require('fun clearTestData(confirmation: String)' in api and '/v1/admin/clear-test-data' in api,
        "Admin clear-test-data action must use the server-owned protected endpoint.")
print("Native release policy verified: manual-only release, separate package identity, Android 14+ and no APK/device build in PR validation.")
