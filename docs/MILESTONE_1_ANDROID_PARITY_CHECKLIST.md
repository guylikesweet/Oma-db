# OmaSales native Android — Milestone 1 parity checklist

This is the acceptance inventory for replacing the Flutter Android client. It is derived from the current `main` branch API surface, Flutter dependencies and known OmaSales requirements. A feature is **not complete** merely because a placeholder screen exists.

## Milestone 1 exit criteria

Milestone 1 is complete only when all applicable items below are implemented in Kotlin/Compose, connected to the existing Flask API, covered by automated tests, and verified in a manually built APK on a real Android device.

### A. App foundation and identity
- [ ] Separate preview package ID `com.omagroup.salesapp.preview`; production package remains unchanged until final cutover.
- [ ] Oma brand assets and approved green/orange design tokens; splash, app icon, typography and dark/light theme.
- [ ] Compose navigation, state restoration, loading/empty/error states, accessibility audit and adaptive layouts for phones/tablets. Phone bottom navigation and tablet navigation rail are implemented; formal accessibility review remains.
- [ ] App version/build information and safe diagnostics.

### B. Authentication, account and access control
- [ ] Real `POST /api/v1/auth/login` integration; parse token, user identity, role and biometric credential.
- [ ] Secure token/credential storage using Android Keystore-backed encryption; never store passwords.
- [ ] `GET /api/v1/auth/me`, logout, session expiry and inactivity handling.
- [ ] Change password, verify password and change username.
- [ ] Biometric opt-in and biometric login, with secure fallback to password.
- [ ] Staff profile, avatar, user list/create/update/deactivate and admin-only access controls.
- [ ] Enforce permissions in UI and rely on server authorization as the security boundary.

### C. Dashboard and navigation
- [ ] Real `/api/v1/dashboard` data, 30-day trend, journey counts and recent sales; remove sample figures from production-capable screens. Bootstrap/sync integration remains part of Milestone 2 offline work.
- [ ] Sales/KPI summaries, recent activity and useful shortcuts. Available dashboard KPIs, 30-day trend, journey counts and recent orders are wired; per-sale outstanding balances are shown, but the current dashboard endpoint does not expose a global outstanding-balance KPI.
- [ ] Refresh, search, retry and meaningful online/error states. Sales history pagination is implemented against the API offset contract; offline queue/sync is Milestone 2.

### D. Products and inventory
- [ ] Product list/detail, search, stock-state filters and product photographs, including thumbnails in the POS product picker. The current Product model/API has no category field or category endpoint, so category UI is not part of API-compatible parity.
- [ ] Create/edit/delete product where permitted (server-side safeguards are wired; archive flow not present in the current API).
- [ ] Product image upload/update/delete.
- [ ] Stock adjustments, stock log/history and cost calculator.
- [ ] Correct loading, validation and permission handling.

### E. Sales and POS
- [ ] Sales list, sale detail, customer selection and customer history.
- [ ] Create sale with product selection, quantities, per-line price overrides, variants and validation (there is no separate discount field in the current API).
- [ ] Preorder and stock-sale handling consistent with current server rules; the current API has no separate retail-versus-wholesale sale type.
- [ ] Sale status and order journey views; do not let client-side status controls override automatic shipment/delivery milestones.
- [ ] Duplicate-submit protection and clear confirmation/error states.
- [ ] Sales report filters and export/print actions supported by the current app.

### F. Settings, administration and reporting
- [ ] Business settings and profile.
- [ ] Staff administration and roles.
- [ ] Sales, inventory and shipping reports.
- [ ] Audit log for authorised administrators.
- [ ] Notification health diagnostics. The current Flask API has no notification-preference endpoint; preference controls are not implementable without a new backend contract and are not required for this native client parity pass.
- [ ] Theme preferences and app settings.

### G. Quality and release safety
- [ ] Unit tests for validation, formatting, permissions, navigation and state handling.
- [ ] API contract tests/mocks for password login, encrypted token storage, bearer auth, PATCH/idempotency payloads, validation failure, expired token, forbidden, rate-limit, server and gateway errors.
- [ ] Compose UI tests for login and critical flows. Login launch and required-field interaction tests are implemented; dashboard/product/sale UI flows still need broader automated coverage.
- [ ] Build reproducibly through the **manual-only** GitHub Actions workflow.
- [ ] Install beside the Flutter production app on the user's Android device.
- [ ] Verify package separation, app launch, login, navigation and core flows.
- [ ] No production database migrations or schema changes required solely by the native client.
- [ ] No claim of milestone completion until the APK build and device verification pass.

## Explicitly outside Milestone 1
These remain in Milestone 2 or 3 of the agreed three-milestone plan:
- Payment collection workflows, Pay Small Small, receipt/invoice/label generation and printing.
- Shipping rates, shipment batches, shared-space discounting, arrival and delivery workflows.
- Annie AI, team chat, voice notes, attachments, reactions and push-notification workflows.
- Offline transaction queue, background synchronisation and conflict resolution.
- iPhone application (removed from scope).
- React/Next.js web replacement and final Flutter retirement.

## Baseline feature inventory observed on `main`
The existing Flask API includes authentication/profile/users, bootstrap/sync/dashboard, products and product images, stock adjustment/log, cost calculator, sales and sale detail/journey/status, reports, settings, audit, notifications, chat and Annie, payments, shipping/rates, batches, invoices and deliveries. The full API is in `app/api.py`; business rules are distributed across `app/services/`. This checklist deliberately separates the Android scope from later payment/fulfilment/AI/offline/iOS/web milestones.

## Current implementation status — 2026-12-10

The implementation branch now includes:
- Native Compose app, Oma green/orange launcher identity, persisted light/dark theme, build diagnostics and responsive phone/tablet navigation.
- Real password login, authenticated session restoration/logout, Keystore-encrypted access/biometric credentials, biometric opt-in/login and server-driven expiry handling.
- Live dashboard KPIs, 30-day trend, journey-stage distribution and recent server-backed sales.
- Product catalogue, name/SKU search, stock-state filters, photos, create/edit/delete, stock adjustment/history and admin landed-cost calculator.
- Paginated sales history with customer/phone/order search; customer selection/history; multi-line preorder and stock-sale creation; server-backed pricing; stable idempotency key across uncertain retries; order detail, journey and permitted status updates.
- Sales, inventory and shipping reports with date range, CSV export and native print dialog.
- Business settings, own profile/avatar update/removal, staff avatar display, staff creation/role/activation management, admin password reset, audit log and appearance settings.
- Shared KMP validation tests; API contract tests for login/session storage, bearer auth, expired sessions, PATCH and sale idempotency payloads, validation/403/429/500/502 responses; Compose login launch and required-field tests.
- A manual-only APK workflow with configurable API base URL and a separate automatic test-only workflow. Production writes remain blocked by default; the test workflow does not assemble or upload APKs.

### Remaining acceptance blockers
1. **Build and automated test verification:** the first CI attempt failed before compilation because the Android SDK setup action invoked the removed legacy sdkmanager tools package. That action has been removed and the workflows now locate the runner's installed sdkmanager directly. A fresh validation run is in progress; its result must be inspected and any source/build failures fixed.
2. **Manual APK build:** the APK workflow must be run manually from GitHub Actions on native-android-migration; the workflow is not automatically triggered by pushes or pull requests.
3. **Physical-device verification:** install the preview beside Flutter on the Samsung S22 Ultra and verify launch, authentication, navigation, products, inventory, sales, reports, settings and staff permissions. This cannot be truthfully marked done without the device test.
4. **Broader automated UI coverage and accessibility review:** login UI coverage exists, but dashboard/product/sale UI journeys and a formal accessibility pass remain open.
5. **Production data safety:** the native preview blocks all business mutations when pointed at the production API. The manual APK workflow defaults to production read-only and accepts a configured API base URL for write-flow testing.
6. **Backend contract limitations:** Product categories, a distinct discount field, a dedicated retail/wholesale sale-type distinction, notification preferences and a global outstanding-balance dashboard KPI are not exposed by the current Flask API/model. The native client does not invent these fields or change production schema for them.

**Milestone 1 remains IN PROGRESS until the CI run succeeds, the manual APK is built. Physical-device acceptance remains a final release check; emulator testing is excluded.** The unchecked exit criteria above are deliberately not represented as verified.
