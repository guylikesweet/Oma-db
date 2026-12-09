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
- Authenticated sign-out and password change; server-side authorization remains authoritative.
- Live dashboard KPIs, 30-day sales trend, journey-stage counts and recent sales from the Flask API; no hard-coded sample business figures.
- Live product catalogue, product creation/editing/deletion with server safeguards, admin cost/dimension management, product photo display/upload/removal, stock adjustment and stock movement history.
- Server-backed landed-cost calculator using the existing rate calculation endpoint (admin-only).
- Live sales list, multi-line preorder/stock-sale cart creation with customer address/city/state/notes, per-line variants, server-backed suggested stock pricing, unique operation IDs, order details, complete server-derived journey timeline, only server-approved manual milestones, verified-payment totals, and permitted order-status updates.
- Sales, inventory and shipping report views; sales report supports date-range inputs and all three reports can export CSV files to Downloads.
- Company settings view/edit for admins, staff profile/avatar upload and removal, username/password self-service, staff creation, role changes, account activation/deactivation, administrator audit-log view and persisted light/dark appearance preference.
- Shared KMP validation and stock-sale pricing rules with common unit tests; Android API contract tests cover bearer auth, expired sessions, forbidden access and rate limiting; a Compose login-launch smoke test runs on an emulator.
- Manual-only APK workflow; tests run before APK assembly. It is deliberately not triggered by pushes or pull requests.

## Important limitations — Milestone 1 is not yet complete

The implementation has not been compiled or run on a physical device in this environment. Do not treat the features above as release-verified until the manual GitHub Actions workflow passes and the APK is installed and exercised on the user's Samsung device.

Remaining parity work includes:
- Product categories and richer standalone product-detail presentation; search by product name/SKU and customer/order ID is implemented.
- A separate discount field or a dedicated retail/wholesale sale type is not exposed by the current Flask sale API; the native POS supports per-line price overrides instead.
- Full role-based authorization testing for all sale status and administrative operations.
- Report print, notification preferences and complete staff profile controls. Push notification health diagnostics are available.
- Full adaptive tablet layouts, accessibility audit, broad API contract tests and verified offline/error/retry behaviour. A Compose login-launch smoke test has been added to the manual emulator build.
- Final splash/brand asset alignment, remaining app settings and release diagnostics. A native Oma green/orange adaptive launcher icon is now included.

Use `docs/MILESTONE_1_ANDROID_PARITY_CHECKLIST.md` as the acceptance inventory. It remains the source of truth for the exit criteria. Milestone 1 must not be marked complete until every applicable item is implemented, tests pass, the manual APK workflow succeeds, and device verification is completed.

## Manual APK build

Open GitHub Actions → **Build OmaSales Native Preview APK**. Select branch `native-android-migration` in the branch selector, then run the workflow manually. It has only a `workflow_dispatch` trigger. The artifact is named `omasales-native-preview-debug`.

Do not merge this branch into `main` or retire Flutter until feature parity, financial integrity, security and device verification have been approved. Milestone 2 covers payments, shipping, fulfilment, Annie/team chat, offline sync and iPhone. Milestone 3 covers the web replacement and production transition.
