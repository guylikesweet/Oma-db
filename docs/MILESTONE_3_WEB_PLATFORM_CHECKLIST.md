# OmaSales Milestone 3 — React/Next.js web replacement and production transition

Status: **IN PROGRESS — implementation is present; functional parity, staging write acceptance and production transition gates remain open**  
Implementation branch: `native-android-migration`  
Production branch: `main` (must remain unchanged during implementation)  
Production Flutter web/mobile clients and production database remain untouched until final cutover approval.

## Objective

Replace the current Flutter Web staff application with a responsive React/Next.js staff application. The Flask API and PostgreSQL database remain the single business backend and source of truth. This is a private operations application for Oma's own owner and staff, not a public storefront, multi-business SaaS product, or customer checkout site.

The new web client must reach functional parity with the accepted native Android workflows and preserve the established server-side business rules. It must not reimplement financial calculations or bypass API authorization.

## Architecture and deployment constraints

- [x] React + Next.js + TypeScript application maintained as source in this repository.
- [x] Static export is built in CI and served by the existing Flask/Render service; no second backend or new paid hosting dependency was introduced.
- [x] Same-origin API requests use the existing authenticated `/api/v1/*` contract.
- [x] Flask/PostgreSQL remain authoritative for identity, roles, permissions, products, stock, sales, payments, shipping, batches, deliveries, audit, chat, Annie and reports.
- [ ] Web client uses the existing configured API for write-flow validation. Production remains read-only until the final transition is explicitly approved.
- [ ] Root and `/webapp/` routing, static assets, deep links, cache headers, health checks and rollback path are verified.
- [ ] Existing Flutter web build/deployment workflow is not allowed to overwrite the new Next.js artifact after cutover. Keep the old production client available until replacement acceptance.

## Feature parity inventory

### Identity, security and shell
- [ ] Password sign-in, session restore, logout, session expiry and inactivity handling.
- [ ] Role-aware navigation and server-enforced authorization; never rely on hidden UI controls as the security boundary.
- [ ] Password verification for sensitive actions where the API requires it.
- [ ] Responsive desktop, tablet and mobile layouts; accessible keyboard navigation, focus states, labels and contrast.
- [ ] Oma green/orange visual identity, polished light/dark themes, loading/empty/error states and useful diagnostics.
- [ ] Secure browser session handling; no password or biometric credential persistence. Clear session data on logout and invalid sessions.

### Core operations
- [ ] Dashboard with live KPIs, 30-day sales trend, journey counts and sync exceptions.
- [ ] Product catalogue, search, filters, product photos, create/edit/archive/delete where API-supported, stock adjustments/history and landed-cost calculator.
- [ ] Sales history, search/pagination, customer history, preorder/stock-sale creation, sale detail and order journey.
- [ ] Payment ledger, payment recording/verification, void with reason, server-generated receipts and print/share.
- [ ] Shipping rates, shipment batches, per-item shared-space discounts, arrival/reversal, reminders and shipping settlement.
- [ ] Delivery queue, same-batch/customer consolidation, delivery status, proof of delivery and server-generated labels.
- [ ] Team chat, pagination, replies, edits/deletes, reactions, photo/voice attachments and @Annie.
- [ ] Annie business answers and permission-filtered context using existing Oma server functionality; no paid external AI API or web search.
- [ ] Push notifications, notification routing and diagnostics where browser/Firebase configuration supports them.
- [ ] Reports, filters, CSV export/print, settings, staff administration, profile and audit log.
- [ ] Offline sale queue and sync behavior, including account scoping, idempotency and conflict visibility, if supported by the agreed browser capability and existing API contract.

### Business invariants that must remain server-authoritative
- Pay Small Small is preorder-only. First payment minimum is supplier cost plus packing cost rounded to the nearest ₦1,000; shipping is excluded.
- Maximum three active payment stages; reject overpayment and duplicate transaction reference/session ID. Corrections are voids with reason and audit history.
- Shared-space shipping discount is captured per eligible preorder sale item at batch creation, applied once to that item's actual arrival-month volume freight only; preserve original and discounted amounts.
- Shipping reminders are due after 35 days; demurrage starts on day 6 (five days to pay).
- Express Air is separate; Normal and Sensitive Air share one rate.
- Batch creation locks the manifest; sales cannot be added after the batch has left origin.
- Delivery consolidation is limited to the same shipment batch and matching normalized customer identity.
- Delivery completion requires recipient name and proof-of-delivery reference.
- Offline sale operations retain their original authenticated staff identity and stable operation ID; sensitive financial/shipping/delivery actions remain online-only unless a specific backend idempotency contract exists.

## Automated verification
- [x] TypeScript strict typecheck and production static build.
- [ ] Unit tests for API client, auth/session lifecycle, permissions, formatting and critical business-facing UI state.
- [ ] Browser tests for sign-in, session restore/expiry, role boundaries and critical end-to-end flows against isolated staging.
- [x] Backend regression suite and API contract tests pass.
- [x] Static asset and deep-link routing tests pass when served through Flask, not only Next dev server.
- [ ] Security review: token handling, XSS exposure, CSRF posture for bearer API, attachment handling, role enforcement and sensitive data leakage.
- [ ] Accessibility and responsive layout review across supported viewport sizes.
- [ ] CI does not build or publish a production APK automatically.

## Final transition gates

- [ ] Milestone 1, Milestone 2 and Milestone 3 implementation inventories reconciled; unresolved work is explicitly recorded.
- [ ] Native Android acceptance, web acceptance and backend regression checks pass. Staging validation is out of scope.
- [ ] Production deployment plan, data/API compatibility review, monitoring and rollback procedure are documented.
- [ ] The replacement is deployed and smoke-tested without destructive schema changes or data loss.
- [ ] Only after explicit final approval: retire the Flutter web/mobile production clients and authorize the manual final APK build/device acceptance. No production cutover or merge to `main` is implied by this checklist.


## Verified evidence — 11 December 2026

- Source commit under validation: `7c625d601171f30f3c9fea275221b6055d13bf4c` on `native-android-migration`.
- GitHub Actions CI run `48858362726`: backend regression suite passed; TypeScript strict check passed; Next.js static export and Flask-compatible export checks passed; Playwright reported **7 passed**; static bundle publishing step succeeded.
- Render staging deployment `dep-dce4u929lscs73ehhfu0` is live on the staging service.
- Deployment smoke output: `STAGING_SCHEMA_SMOKE_OK` with Alembic head `oma20261208_delivery_history`, 11 required tables and 35 required columns; `STAGING_WEB_SMOKE_OK root_redirect=302 web_entrypoint=200 static_js=200 deep_link=200 login=200 profile=200 dashboard=200 read_api_routes=15`.
- Staging data counts remain zero for sales, sale payments, shipment batches, deliveries and chat messages. Do not infer that financial/operational write paths have been accepted.
- The latest native Android instrumentation workflow remains a separate open gate; passing web CI does not clear the Android emulator test.

## Current baseline findings

- The repository currently serves compiled Flutter Web from `app/static/webapp/`; `app/webapp.py` serves that bundle and falls back to its `index.html`.
- `app/__init__.py` redirects the root route to `/webapp/`; `/classic` is retired and redirects to the same app.
- `mobile/lib/data/api_client.dart` is the existing Flutter API client. The Flask API already exposes the major staff operations under `/api/v1/*`.
- `.github/workflows/build-oma-web.yml` currently builds Flutter Web and commits its compiled bundle only on `main`. It must be replaced or safely gated before any production transition so it cannot overwrite the Next.js bundle.
- No React/Next.js application source existed on the migration branch at the start of Milestone 3.

## Follow-up implementation — 11 December 2026 (not acceptance)

- Sales and payment history no longer stop at a fixed 300-record fetch. The web client requests 100 records at a time and exposes a Load more action, backed by the existing `/api/v1/sales?limit=&offset=` endpoint.
- Shipment-batch eligibility now traverses all sales pages (500 per request) before applying the eligibility filter; it no longer silently excludes eligible sales after the first 500 records.
- Added a Playwright regression that verifies the second sales page is fetched and that records 101–150 become visible after Load more.
- CI run `48870186725` on source commit `75c3e527309373e7fb9060e2fe37202622a7fcbc`: backend suite **69 passed**; TypeScript strict check passed; all required Firebase Web build secrets validated; Next.js static export and Flask service-worker smoke passed; **17 Playwright tests passed**. The static bundle remains available in commit `af13d07cf860d9ee2268b8b09eaf1a48e633b4fd`.
- These changes improve code-level coverage but do not validate real live staging write workflows (out of scope). Staging sales, payments, batches and delivery writes remain unaccepted until safely exercised with isolated test data.

## Implementation snapshot — 11 December 2026 (not acceptance)

The migration branch now contains a Next.js 15 / React 19 / TypeScript static-export application in `web-next/`, with a Flask-served bundle in `app/static/next-web/`. The source implementation includes staff sign-in/session restore/logout, role-aware navigation, dashboard, product catalogue and stock history, landed-cost calculator, multi-line sale entry with customer delivery details, payment ledger and server-generated receipt downloads, shipping rates and settlement, selectable eligible shipment sales with per-item discount input, ready-delivery selection and consolidation suggestions, delivery status/evidence/history and label preparation, reports with CSV/print, chat attachments/reactions/replies/edit/delete and polling, private Annie chat, notification diagnostics/test-send, settings, profile and staff administration. It also includes an IndexedDB queue for unpaid Pending sales with account scoping, stable operation IDs, automatic reconnect sync and visible conflict states.

The following are still open and must not be represented as accepted:
- **15 Playwright tests passed** on CI run `48868903909`, including session restore and logout cleanup, staff/admin navigation boundaries, pagination beyond 100 sales, batch selection beyond 500 sales, server-side search, offline queue/account isolation, CSV formula-injection protection, WCAG A/AA checks on login/dashboard and phone/tablet/desktop overflow checks. These tests use mocked APIs and do not prove staging financial writes.
- Sales and payment history use 100-record server-side pages with Load more. Search is applied by the API before pagination across order ID, customer name/phone/address/city/state, product name and SKU; SQL `DISTINCT` prevents duplicate sales when several lines match. Customer-specific history views still require parity review.
- Batch selection now loads all sales through successive 500-record API pages before filtering eligible preorder sales, and captures discounts per eligible sale item; full batch creation, actual arrival-month freight settlement, reversal and duplicate-discount behavior still require staging write validation.
- Offline sale queue is implemented for unpaid Pending sales with account scoping, stable operation IDs, automatic reconnect sync and visible conflicts; it still needs configured API write validation and security review. Session restore/logout and staff-versus-admin navigation are now covered by mocked browser tests; API staff/admin mutation boundaries have backend tests. Full server-side authorization review remains open. Browser push registration, token refresh/removal, foreground/background notifications and click-through to chat are implemented. GitHub CI confirms all required Firebase Web secrets, including the Web app ID and VAPID key. The staging Render service (not used for this migration) does **not** currently have `FIREBASE_CREDENTIALS_JSON`, so server-side FCM delivery is not yet operational there.
- Full API authorization/role matrix, sensitive-action verification, secure-session/XSS/CSRF review and attachment security remain unverified. Initial accessibility checks pass for login and dashboard; responsive overflow checks pass at 375px, 768px and 1440px. Full screen-by-screen accessibility and viewport review remains open. CSV formula injection protection is implemented and unit-tested.
- Staging currently has no real sales/payment/batch/delivery/chat records, so its existing read-only smoke test does not validate financial or operational writes.
- Staging deployment `dep-dce4u929lscs73ehhfu0` remains live on commit `7c625d601171f30f3c9fea275221b6055d13bf4c`; root redirect, web entrypoint, static JavaScript, deep link, administrator login, profile, dashboard and 15 read-only API routes passed. The latest static bundle is commit `af13d07cf860d9ee2268b8b09eaf1a48e633b4fd` and still requires a staging deploy. No staging financial/operational write data has been created.
- Production remains on the existing Flutter web client. No production cutover, Flutter retirement, APK build, or merge to `main` is authorized by this implementation work.
