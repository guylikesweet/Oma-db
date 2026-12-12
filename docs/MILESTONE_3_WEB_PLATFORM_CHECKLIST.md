# OmaSales Milestone 3 — Web platform parity and security

Status: **IN PROGRESS — application source and baseline browser tests exist; security, accessibility and parity acceptance remain open**  
Implementation branch: `native-android-migration`  
Production branch: `main` (unchanged). Production client and database remain untouched.

## Objective and scope
The React/Next.js application is a private staff workspace for Oma's own owner and staff. It is not a public storefront, customer checkout site or multi-business SaaS. Flask/PostgreSQL remain the sole business backend and source of truth. The web client must use existing API contracts and preserve server-side business rules.

## Architecture and hosting
- [x] React + Next.js + TypeScript source lives in `web-next/`.
- [x] Static export is served through the existing Flask/Render application; no second backend or new hosting service was introduced.
- [x] Authenticated same-origin `/api/v1/*` requests use the existing bearer-token API.
- [x] Root and `/webapp/` routes, static export and Flask-compatible asset fallback have automated checks.
- [ ] Reconcile the legacy Flutter web build workflow with the future cutover plan before any production transition; no production workflow or deployment is changed in this milestone work.

## Feature-parity inventory
### Implemented in source
- [x] Staff password sign-in, session restore, sign-out and invalid-session handling.
- [x] Role-aware navigation and staff/admin presentation.
- [x] Dashboard, product catalogue, search, stock history, product photos and landed-cost calculator.
- [x] Sales entry/history/detail, server-side search and pagination, customer delivery details and journey.
- [x] Payment ledger, verification/void actions, server-generated receipt download and print/share paths.
- [x] Shipping rates, locked batch creation, per-item shared-space discount inputs, arrival/reversal, reminders and settlement.
- [x] Delivery queue, same-batch consolidation suggestions, status/proof fields and server-generated labels.
- [x] Team chat, pagination/polling, replies, edits/deletes, reactions, photo/voice attachments and @Annie interaction.
- [x] Annie business context through Oma's server; no paid external AI API or web search.
- [x] Browser push registration/unregistration and notification diagnostics when Firebase/browser support is configured.
- [x] Reports, CSV export/print, settings, profile, staff administration and audit views.
- [x] Encrypted IndexedDB offline queue for unpaid Pending sales, account scoping, stable operation IDs, reconnect sync and visible conflict state.
- [x] Fixed the offline IndexedDB key to include both account ID and operation ID; version-3 upgrade migrates existing records without exposing their encrypted payloads.

### Feature-parity checks still open
- [ ] Complete a screen-by-screen comparison against accepted native Android behavior, especially customer-specific history, offline conflict recovery, notification routing, chat attachment expiry/playback and all payment/shipping/delivery edge cases.
- [ ] Verify sensitive actions request the same server-side verification/reason requirements as Android.
- [ ] Confirm any unsupported native-only capability is explicitly recorded rather than represented by a placeholder or false parity claim.

## Web security and authorization audit
### Source findings
- Bearer token is held in `sessionStorage`, not `localStorage`; it is cleared on sign-out and HTTP 401. This is still JavaScript-readable and remains an XSS exposure if an injection flaw is introduced.
- API requests set `Authorization: Bearer ...`, use `cache: no-store`, and do not opt into cookie credentials. The bearer-only API design reduces classic cookie-CSRF exposure; it does not replace server authorization.
- The React workspace renders ordinary values through React text nodes; no `dangerouslySetInnerHTML` or direct `innerHTML` sink was found in the reviewed workspace source.
- UI navigation hides administrator-only sections for staff, but the Flask API remains the security boundary. Existing backend permission tests assert 403 for selected administrator-only endpoints.
- Binary/document requests attach the bearer token and clear the session on 401. Attachment URLs, upload size/type checks, authorization and content handling still need an endpoint-by-endpoint audit.

### Automated security evidence still required
- [ ] Expand the backend role matrix to cover every admin-only read/write endpoint, cross-user profile/staff mutation, internal-cost data, payment void, batch/rate administration, audit, Annie private context and notification diagnostics.
- [ ] Add browser tests for 401/403 handling, session storage cleanup, staff/admin data visibility, sensitive-data non-disclosure and attachment authorization.
- [ ] Review CSP/security headers, same-origin/static asset policy, file upload/download handling, external links, error logging and session inactivity/expiry behavior.
- [ ] Do not treat hidden navigation or a mocked browser API as proof of backend authorization.

## Accessibility and responsive review
- [x] Playwright axe checks exist for login, dashboard, staff operational views and administrator-only views using WCAG 2.1 A/AA tags.
- [x] Responsive overflow checks exist at 375px, 768px and 1440px for critical operational views.
- [ ] Extend automated accessibility assertions to all forms, dialogs, tables, chat/attachment controls, validation/error states and notification flows.
- [ ] Complete keyboard-only navigation, focus visibility/order, accessible names, contrast, zoom/text scaling and screen-reader review. Axe passing does not replace manual review.

## Automated evidence
- [x] TypeScript strict typecheck and Next.js static build are in CI.
- [x] Playwright coverage includes sign-in, session restore/logout/expiry, staff/admin navigation boundaries, pagination/search, offline queue behavior and CSV safety.
- [x] Backend API authorization and business-rule regression suites run separately from browser tests.
- [ ] Latest web CI, including the new same-operation-ID/two-account offline regression, must pass on the final branch head.
- [ ] Complete the web security/authorization and accessibility test inventory above before closing this milestone.

## Business invariants
- Pay Small Small is preorder-only. First payment minimum is supplier cost plus packing cost rounded to the nearest ₦1,000; shipping is excluded.
- Maximum three active payment stages; reject overpayment and duplicate transaction reference/session ID. Corrections are voids with reason and audit history.
- Shared-space discount is captured per eligible preorder item at batch creation and applied once to that item's actual arrival-month volume freight only; preserve original and discounted amounts.
- Reminders are due after 35 days; demurrage starts on day 6. Express Air is separate; Normal and Sensitive Air share one rate.
- Batch manifests lock at creation. Delivery consolidation is restricted to the same batch and normalized customer identity. Delivery completion requires recipient name and proof reference.
- Offline sales remain bound to their original staff account and operation ID. Payments, shipment transitions and delivery status changes remain online-only.

## Explicit exclusions and release sequencing
- iOS/iPhone source, targets and build workflows are removed from scope.
- Staging environments, credentials, workflows and tests are excluded.
- Emulators/simulators are excluded; backend, JVM and browser automated tests remain required.
- No merge to `main`, production deployment, production cutover or Flutter retirement is authorized by this checklist.
- The manual Android APK build is a post-milestone action and must not run until Milestones 1, 2 and 3 are complete.

## Evidence baseline — 12 December 2026
- On commit `00f957a`, CI reported backend 81 passed, web Playwright 23 passed and Android shared/JVM tests passed. The Android validation job also packaged instrumentation and a transient debug app APK as an unintended Gradle dependency; the automatic workflow has since been changed to compile test sources only. These baseline results do not validate later commits.
- Subsequent changes fixed staff-account isolation in Android and web offline stores and added account-collision regression tests. Their CI runs must be verified on the exact final head.
- No manual APK workflow, emulator run, production deploy or merge to `main` has been performed. A transient debug app APK was assembled by an earlier automatic CI job; that behavior has been removed from the validation workflow.