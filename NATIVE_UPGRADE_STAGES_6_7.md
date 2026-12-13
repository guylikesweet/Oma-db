# Native Android migration — Stages 6 and 7

**Branch:** `native-android-migration`  
**Production branch:** `main` (not modified)

## Stage 6 — operational workspace completion

### Delivered in the native application
- Dedicated searchable customer directory, consolidated by normalized phone number when present, with order history and address/phone context sourced from the existing sales API.
- Existing product catalogue and stock workspace retained, including stock filters, stock adjustments, stock movement history, product details, and server-side validation.
- Existing sales, shipping, delivery, reports, staff and team-chat destinations remain reachable from native navigation.
- Courier rates are exposed in the Shipping workspace as a separate administration panel. It lists rates and supports create/update/delete with operation IDs; edit controls are admin-only.
- Primary-admin-only Annie private PA is available only when the server-provided user record identifies the primary administrator. Team memo drafts require explicit review and confirmation before the send-to-team endpoint is called.
- Admin-only Clear Test Data action uses the existing server endpoint and exact confirmation phrase `DELETE ALL TEST DATA`. The backend remains the authority for administrator authorization and destructive operation semantics. The server's data-clear service preserves Products and Users and deletes dependent records through the ORM so sync deletion events are emitted.

### Safety and data boundaries
- No customer or order records are fabricated; the directory is derived from paginated server sales.
- Shipping remains separate from product balance.
- The native app does not locally implement destructive deletion, payment eligibility, or freight pricing rules.
- Clear Test Data is disabled when writes are not permitted by the configured API environment.
- Private Annie and destructive administration rely on server-side authorization; hiding a client control is not treated as an authorization boundary.

### Automated evidence added
- Compose test for customer-directory navigation and order history.
- API contract tests for courier rate operations, private Annie endpoints and server-denied access, and clear-test-data endpoint/authorization behaviour.
- Existing navigation, receipt, shipping, delivery and sale regression coverage remains in the suite.

## Stage 7 — release readiness and guardrails

- Native package ID remains `com.omagroup.salesapp.native`; Flutter remains `com.omagroup.salesapp`.
- Minimum Android API remains 34 (Android 14); target API remains 36.
- The native release workflow is manually dispatched only and explicitly checks out `native-android-migration`.
- The native PR validation workflow runs unit tests and compiles instrumentation test sources only. It does not assemble an APK, install an APK, launch an emulator, or run connected device tests.
- `scripts/check_native_release_policy.py` is executed by native PR validation to fail closed if package identity, minimum SDK, branch checkout, manual-only release, or no-APK/no-device validation constraints drift.
- Release workflow validates HTTPS API URL, version code, required Firebase and signing secrets, keystore alias, APK package identity, SDK metadata, version code and APK signature before publishing the release artifact.
- Release build is deliberately not triggered by this work; no APK was generated or installed.

## Validation status

The final source commit for this stage is subject to the GitHub Actions runs linked from the branch. A successful run is required before marking automated acceptance as passed. The PR validation is not a substitute for the deferred final device acceptance run. No claim is made that printer hardware, push delivery on a physical device, or process-death behaviour has been verified on-device.

## Deferred final acceptance

After all migration stages are complete, perform the separately approved manual release build and final real-device acceptance on Android 14+ hardware. Verify separate installation beside the Flutter app, sign-in and encrypted-session persistence, notification delivery/token rotation, receipt share/print handoff, customer and order navigation, stock mutation, shipping and delivery operations, private-admin access, and destructive-admin confirmation in a controlled non-production environment.
