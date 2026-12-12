# OmaSales native Android — Milestone 1 parity checklist

This is the acceptance inventory for the Android-only native client on `native-android-migration`. It is derived from the production API contract and known OmaSales requirements. A feature is **not complete** merely because a placeholder screen exists.

## Milestone 1 exit criteria

Milestone 1 is complete when the applicable Android foundation, parity, permission, accessibility and automated-test criteria below are implemented and supported by passing automated evidence. Per the agreed sequence, the manual APK build and physical-device acceptance happen only after Milestones 1, 2 and 3 have all passed their gates.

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
- [ ] Confirm the manual-only APK workflow remains isolated from automatic CI. Run it only after all three milestones are complete.
- [ ] After the post-milestone APK build, verify package separation, app launch, login, navigation and core flows on a physical Android device.
- [ ] No production database migrations or schema changes required solely by the native client.
- [ ] No claim of milestone completion until automated implementation, test and accessibility gates pass. APK build and physical-device verification are post-milestone release acceptance.

## Explicitly outside Milestone 1
These remain in Milestone 2 or 3 of the agreed three-milestone plan:
- Payment collection workflows, Pay Small Small, receipt/invoice/label generation and printing.
- Shipping rates, shipment batches, shared-space discounting, arrival and delivery workflows.
- Annie AI, team chat, voice notes, attachments, reactions and push-notification workflows.
- Offline transaction queue, background synchronisation and conflict resolution.
- React/Next.js web replacement and final Flutter retirement.

## Baseline feature inventory observed on `main`
The existing Flask API includes authentication/profile/users, bootstrap/sync/dashboard, products and product images, stock adjustment/log, cost calculator, sales and sale detail/journey/status, reports, settings, audit, notifications, chat and Annie, payments, shipping/rates, batches, invoices and deliveries. The full API is in `app/api.py`; business rules are distributed across `app/services/`. This checklist deliberately separates the Android foundation from the later payment/fulfilment/AI/offline and web milestones.

## Implementation and evidence reconciliation — 2026-12-12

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
1. **Compose UI evidence:** login launch/required-field tests and authenticated dashboard/product/sales/reports navigation tests exist, alongside UI contract tests for the Milestone 2 screens. The current workflow compiles instrumentation tests but does not execute them because emulators are excluded. Broader automated UI assertions and executable no-emulator coverage remain open.
2. **Permissions review:** manifest/runtime handling is present for internet, biometrics, microphone and Android 13+ notifications. Photo selection uses the system picker and file output uses scoped MediaStore APIs. Automated checks still need to verify permission-denied, permission-revoked and retry paths; no camera or broad storage permission is declared.
3. **Accessibility review:** image descriptions and labelled navigation are present in key areas, but a full Compose semantics audit (touch target sizes, TalkBack labels/order, text scaling, contrast and keyboard/focus navigation) is not yet evidenced.
4. **Current automated validation:** Android shared and JVM unit tests must pass on the final milestone head. Instrumentation source compilation is not evidence that device-driven Compose tests ran. CI results must be checked against the exact final commit.
5. **Post-milestone release acceptance:** only after Milestones 1–3 are complete, run the manual-only APK workflow, then perform physical-device installation and core-flow acceptance. Neither action is an earlier milestone prerequisite.
6. **API limitations:** product categories, a distinct discount field, a dedicated retail/wholesale sale-type distinction, notification preferences and a global outstanding-balance dashboard KPI are not exposed by the current Flask API/model. The native client must not invent these fields or change production schema to simulate them.

**Milestone 1 remains IN PROGRESS.** The manual/distributable APK workflow has not been run and no emulator has been used. A prior automatic CI job did assemble a transient debug app APK as a dependency of instrumentation packaging; that was unintended and has now been removed from the automatic validation workflow. The final manual APK build remains deferred until all three milestones are complete.
