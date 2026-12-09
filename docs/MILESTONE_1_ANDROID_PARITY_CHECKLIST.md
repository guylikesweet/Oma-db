# OmaSales native Android — Milestone 1 parity checklist

This is the acceptance inventory for replacing the Flutter Android client. It is derived from the current `main` branch API surface, Flutter dependencies and known OmaSales requirements. A feature is **not complete** merely because a placeholder screen exists.

## Milestone 1 exit criteria

Milestone 1 is complete only when all applicable items below are implemented in Kotlin/Compose, connected to the existing Flask API, covered by automated tests, and verified in a manually built APK on a real Android device.

### A. App foundation and identity
- [ ] Separate preview package ID `com.omagroup.salesapp.preview`; production package remains unchanged until final cutover.
- [ ] Oma brand assets and approved green/orange design tokens; splash, app icon, typography and dark/light theme.
- [ ] Compose navigation, state restoration, loading/empty/error states, accessibility labels and adaptive layouts for phones/tablets.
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
- [ ] Sales/KPI summaries, recent activity, outstanding balances and useful shortcuts.
- [ ] Refresh, search, retry and meaningful online/error states; pagination remains to be completed for long datasets. Offline queue/sync is Milestone 2.

### D. Products and inventory
- [ ] Product list/detail, search, filters, categories and product photographs.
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
- [ ] Notification preferences and diagnostics.
- [ ] Theme preferences and app settings.

### G. Quality and release safety
- [ ] Unit tests for validation, formatting, permissions, navigation and state handling.
- [ ] API contract tests/mocks for success, validation failure, expired token, forbidden, rate-limit and server errors.
- [ ] Compose UI tests for login, dashboard, product and sale-critical flows.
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
- Native SwiftUI iPhone application.
- React/Next.js web replacement and final Flutter retirement.

## Baseline feature inventory observed on `main`
The existing Flask API includes authentication/profile/users, bootstrap/sync/dashboard, products and product images, stock adjustment/log, cost calculator, sales and sale detail/journey/status, reports, settings, audit, notifications, chat and Annie, payments, shipping/rates, batches, invoices and deliveries. The full API is in `app/api.py`; business rules are distributed across `app/services/`. This checklist deliberately separates the Android scope from later payment/fulfilment/AI/offline/iOS/web milestones.

## Current implementation status — 2026-12-09
The branch has progressed beyond the original visual prototype and now includes a native Oma green/orange adaptive launcher icon. It now includes a real authenticated API client, Android Keystore-backed encrypted session storage, explicit biometric opt-in and biometric-login UX, live dashboard, product creation/editing and photo display/upload/removal, stock adjustment/history, admin landed-cost calculation, multi-line sales cart with customer details/variants, detail/full journey timeline/manual milestone controls/status, sales/inventory/shipping reports with CSV export, editable company settings, username/password self-service, staff profile/avatar management, staff administration, role changes, account activation/deactivation, administrator audit-log viewing and persisted light/dark appearance preference, and shared KMP validation tests.

The following exit requirements are still open: product categories and complete product-detail presentation; per-line discount representation beyond price overrides (no distinct discount field exists), and any future dedicated retail/wholesale pricing contract; comprehensive role-based authorization testing; report printing; notification preferences; full profile/avatar parity (staff photo upload/display/removal is implemented); full adaptive tablet/accessibility coverage; broader API contract and Compose critical-flow coverage (API tests now cover bearer auth, expired sessions, 403 and 429; UI test currently covers login launch only); and successful manual APK plus physical-device verification.

**Milestone 1 remains IN PROGRESS.** Code has been committed to `native-android-migration`, but no successful build or device verification has been observed. The acceptance checkboxes above are intentionally not checked until their implementation and verification evidence exist.
