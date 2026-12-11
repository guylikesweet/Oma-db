# OmaSales Milestone 3 — React/Next.js web replacement and production transition

Status: **IN PROGRESS — web replacement not yet implemented or accepted**  
Implementation branch: `native-android-migration`  
Production branch: `main` (must remain unchanged during implementation)  
Production Flutter web/mobile clients and production database remain untouched until final cutover approval.

## Objective

Replace the current Flutter Web staff application with a responsive React/Next.js staff application. The Flask API and PostgreSQL database remain the single business backend and source of truth. This is a private operations application for Oma's own owner and staff, not a public storefront, multi-business SaaS product, or customer checkout site.

The new web client must reach functional parity with the accepted native Android/iPhone workflows and preserve the established server-side business rules. It must not reimplement financial calculations or bypass API authorization.

## Architecture and deployment constraints

- [ ] React + Next.js + TypeScript application maintained as source in this repository.
- [ ] Static export is built in CI and served by the existing Flask/Render service; do not introduce a second production backend or a new paid hosting dependency without explicit approval.
- [ ] Same-origin API requests use the existing authenticated `/api/v1/*` contract.
- [ ] Flask/PostgreSQL remain authoritative for identity, roles, permissions, products, stock, sales, payments, shipping, batches, deliveries, audit, chat, Annie and reports.
- [ ] Web client uses the existing staging API for write-flow validation. Production remains read-only until the final transition is explicitly approved.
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
- [ ] TypeScript strict typecheck and production static build.
- [ ] Unit tests for API client, auth/session lifecycle, permissions, formatting and critical business-facing UI state.
- [ ] Browser tests for sign-in, session restore/expiry, role boundaries and critical end-to-end flows against isolated staging.
- [ ] Backend regression suite and API contract tests pass.
- [ ] Static asset and deep-link routing tests pass when served through Flask, not only Next dev server.
- [ ] Security review: token handling, XSS exposure, CSRF posture for bearer API, attachment handling, role enforcement and sensitive data leakage.
- [ ] Accessibility and responsive layout review across supported viewport sizes.
- [ ] CI does not build or publish a production APK automatically.

## Final transition gates

- [ ] Milestone 1, Milestone 2 and Milestone 3 implementation inventories reconciled; unresolved work is explicitly recorded.
- [ ] Native Android and iPhone acceptance, web acceptance, backend regression and staging financial/operational tests pass.
- [ ] Production deployment plan, data/API compatibility review, monitoring and rollback procedure are documented.
- [ ] The replacement is deployed and smoke-tested without destructive schema changes or data loss.
- [ ] Only after explicit final approval: retire the Flutter web/mobile production clients and authorize the manual final APK build/device acceptance. No production cutover or merge to `main` is implied by this checklist.

## Current baseline findings

- The repository currently serves compiled Flutter Web from `app/static/webapp/`; `app/webapp.py` serves that bundle and falls back to its `index.html`.
- `app/__init__.py` redirects the root route to `/webapp/`; `/classic` is retired and redirects to the same app.
- `mobile/lib/data/api_client.dart` is the existing Flutter API client. The Flask API already exposes the major staff operations under `/api/v1/*`.
- `.github/workflows/build-oma-web.yml` currently builds Flutter Web and commits its compiled bundle only on `main`. It must be replaced or safely gated before any production transition so it cannot overwrite the Next.js bundle.
- No React/Next.js application source existed on the migration branch at the start of Milestone 3.
