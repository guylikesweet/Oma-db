# OmaSales Native Migration — Milestone 1

This is the isolated native Android implementation track. It does not replace the live Flutter application or modify the production database schema.

## Architecture

- Android UI: Kotlin + Jetpack Compose / Material 3.
- Shared business validation: Kotlin Multiplatform common code.
- Future iPhone UI: SwiftUI consuming the shared Kotlin module.
- Backend and source of truth: existing Flask API and PostgreSQL on Render.
- Web replacement: React / Next.js in Milestone 3.
- Android package: `com.omagroup.salesapp.preview`; production Flutter remains `com.omagroup.salesapp`.
- Minimum Android version: API 34 (Android 14).

## Implemented in this branch

- Real staff sign-in through `POST /api/v1/auth/login`, followed by authenticated profile/session validation.
- Access token and returned biometric credential are encrypted with AES-GCM using an Android Keystore-managed key. Passwords are never persisted.
- Authenticated sign-out and password change; server-side authorization remains authoritative. The preview defaults to read-only when connected to the production API; all business mutations are blocked client-side unless a non-production API base URL is configured.
- Live dashboard KPIs, 30-day sales trend, journey-stage counts and recent sales from the Flask API; no hard-coded sample business figures.
- Live product catalogue, name/SKU search and stock-state filters, product creation/editing/deletion with server safeguards, admin cost/dimension management, product photo display/upload/removal, real product thumbnails in the POS picker, stock adjustment and stock movement history.
- Server-backed landed-cost calculator using the existing rate calculation endpoint (admin-only).
- Live paginated sales list with customer/phone/order search, multi-line preorder/stock-sale cart creation with customer address/city/state/notes, per-line variants, server-backed suggested stock pricing, stable idempotency keys retained across uncertain retries, order details, complete server-derived journey timeline, only server-approved manual milestones, verified-payment totals, and permitted order-status updates.
- Sales, inventory and shipping report views; sales report supports date-range inputs, all three reports export CSV files to Downloads and open the native Android print dialog.
- Company settings view/edit for admins, own staff profile/avatar upload and removal, staff avatar display, username/password self-service, staff creation, role changes, account activation/deactivation, administrator password reset, audit-log view and persisted light/dark appearance preference.
- Adaptive phone bottom navigation and tablet/wide-screen navigation rail; shared KMP validation and stock-sale pricing rules with common unit tests; Android API contract tests cover password login, encrypted session storage, bearer auth, expired sessions, PATCH payloads, sale idempotency keys, forbidden access, rate limits and server/gateway errors; a Compose login-launch smoke test runs on an emulator.
- Manual-only APK workflow; tests run before APK assembly. It is deliberately not triggered by pushes or pull requests. A separate native-only validation workflow runs tests on pushes/pull requests and never assembles or uploads an APK.

## Important limitations — Milestone 1 is not yet complete

The code has not yet passed a complete build/test run or been exercised on a physical device. Validation exposed SDK package/version mismatches; the workflow now targets Android API 37.1, which the selected Compose BOM requires, and enables the KMP Android host-test source set. A fresh validation run is in progress. Do not treat the features above as release-verified until validation and the manual APK workflow pass and the APK is installed and exercised on the user's Samsung device.

Remaining parity work includes:
- Product categories cannot be implemented without changing the current backend Product model/API: neither exposes a category field or category endpoint. Product detail information is shown in catalogue cards; richer standalone product detail remains open.
- A separate discount field or a dedicated retail/wholesale sale type is not exposed by the current Flask sale API; the native POS supports per-line price overrides instead.
- Full role-based authorization testing for all sale status and administrative operations.
- Notification preference controls are not exposed by the current Flask API; native push health diagnostics are available. Staff password reset and staff avatar display are now implemented; admins can only change their own profile photo through the current profile API.
- Formal accessibility audit and full offline queue/sync are not complete (offline sync belongs to Milestone 2). Native API tests now cover common success/error contracts, but full end-to-end product/sale UI coverage and physical-device verification remain open.
- Final splash/brand asset alignment and remaining app settings. A native Oma green/orange adaptive launcher icon, app version display and notification diagnostics are included.

Production writes are disabled by default in the native preview. Use a staging API URL in the manual build workflow to test mutations; never enable experimental writes against production.\n\nUse `docs/MILESTONE_1_ANDROID_PARITY_CHECKLIST.md` as the acceptance inventory. It remains the source of truth for the exit criteria. Milestone 1 must not be marked complete until every applicable item is implemented, tests pass, the manual APK workflow succeeds, and device verification is completed.

## Manual APK build

Open GitHub Actions → **Build OmaSales Native Preview APK**. Select branch `native-android-migration` in the branch selector, then run the workflow manually. It has only a `workflow_dispatch` trigger. The artifact is named `omasales-native-preview-debug`.

Do not merge this branch into `main` or retire Flutter until feature parity, financial integrity, security and device verification have been approved. Milestone 2 covers payments, shipping, fulfilment, Annie/team chat, offline sync and iPhone. Milestone 3 covers the web replacement and production transition.
