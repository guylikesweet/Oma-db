# OmaSales Milestone 3 — Web platform parity and security

Status: **IN PROGRESS — automated security, authorization, keyboard/reflow and business-workflow parity suites pass on the current head; manual assistive-technology and visual acceptance remain open**  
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

## Source-to-evidence reconciliation — audit on 2026-12-12

Audit target: branch `native-android-migration`, head `a3da00e1bc4cca1d03b2e85cd640c908d252e344`. This section distinguishes source presence, automated evidence, and acceptance that cannot be inferred from mocked tests.

### Security and authorization

| Checklist claim | Source reviewed | Evidence / disposition |
|---|---|---|
| Bearer-only API and session lifecycle | `web-next/lib/api.ts`, `web-next/app/workspace.tsx` | Source confirms token is held in `sessionStorage`, attached as Authorization bearer, requests use `cache: no-store`, 401 clears token and dispatches expiry event, logout clears token. Browser tests cover restore, logout and expired-session return. **Still open:** JS-readable token remains exposed to any successful same-origin script injection; no independent XSS threat-model sign-off. |
| Role-aware navigation | `web-next/app/workspace.tsx` | UI hides Annie for non-primary-admin and Staff/Audit for non-admin. Playwright covers staff navigation hidden and primary-admin navigation visible. **Not authorization proof:** API checks remain authoritative. |
| Server-side admin restrictions and internal-cost redaction | `tests/test_api_permissions.py`, API routes in `app/api.py` | Backend tests prove 403 for the enumerated admin endpoints and null redaction of cost/profit fields for staff product responses. Latest backend suite passed. **Still open:** endpoint-by-endpoint role matrix is not exhaustive; expand coverage for every sensitive read/write, attachment, notification diagnostic, cross-user mutation and owner-only operation. |
| Annie private conversation | `app/api.py` private-chat handlers | Source explicitly checks both `is_admin` and `is_primary_admin`; the current permission test covers private-chat GET/POST denial for staff. Keep owner-only send-to-team and cross-owner data isolation in the expanded matrix. |
| Security headers and CSRF | `app/__init__.py`, `app/csrf.py`, `tests/test_security_headers.py`, `tests/test_csrf.py` | Source sets CSP, frame denial, nosniff, HSTS on HTTPS, referrer and permissions policies; classic session mutations use same-origin/CSRF protection; bearer API is exempt by design. Existing tests cover representative header and CSRF cases. **Still open:** production proxy/header behavior and deployed policy review; do not treat test-client checks as deployment verification. |
| Upload/download and media authorization | `app/api.py`, `web-next/app/workspace.tsx` | Source uses authenticated blob requests and time-limited, user-bound voice-media tokens; photo attachment endpoint requires bearer auth and applies account-created-date checks. **Still open:** complete route-by-route upload size/type/content validation, authorization matrix for every attachment and receipt path, expiry/revocation and cross-account negative tests. |
| Error/session handling | `web-next/lib/api.ts` | 401 expiry is implemented and browser-tested. 403 is surfaced as an API error but has no dedicated browser regression proving the session is retained and sensitive UI remains inaccessible. Add that test before sign-off. |

### Accessibility and responsive behavior

| Checklist claim | Source reviewed | Evidence / disposition |
|---|---|---|
| Axe WCAG A/AA scans | `web-next/tests/accessibility.spec.ts` | Tests scan login, dashboard, staff operational tabs and admin-only tabs using axe WCAG 2.1 A/AA tags. The current Playwright job passed all 24 tests on the audited head. The API is mocked, so these scans validate rendered UI states only. |
| Responsive overflow | `web-next/tests/accessibility.spec.ts`, `web-next/tests/workspace.spec.ts` | Browser tests exercise 375px, 768px and 1440px widths and assert no page-level horizontal overflow. Current browser suite passed. Coverage is on selected workspace views, not every dialog, validation state or attachment interaction. |
| Keyboard and focus | `web-next/tests/accessibility.spec.ts`, `web-next/tests/workspace.spec.ts` | A navigation focus smoke assertion exists. **Still open:** full keyboard-only traversal, focus order/return for dialogs, visible focus on every interactive control, escape behavior, and keyboard access to chat/attachment and data-table actions. |
| Contrast, zoom, text scaling and screen readers | CSS and JSX in `web-next/app/` | No complete automated evidence or manual assistive-technology acceptance was found. **Still open:** contrast sampling for all states, 200%/400% zoom and text resize, semantic landmarks/table names/live-region announcements, and screen-reader review. Axe alone is insufficient. |

### Feature parity and behavior

| Checklist claim | Source reviewed | Evidence / disposition |
|---|---|---|
| Staff workspace screens and workflows | `web-next/app/workspace.tsx` | Source contains the listed staff tabs and API-backed operations. Playwright covers sign-in, session lifecycle, role-aware navigation, product cost visibility, profile endpoint selection, sale entry, pagination/search, offline queue account isolation/reconnect, and batch selection beyond 500 rows. |
| Offline queue confidentiality/account separation | `web-next/lib/offlineQueue.ts` | Source uses a non-exportable AES-GCM key in IndexedDB, encrypted payloads, composite account+operation key, and lazy migration of legacy plaintext records. Browser tests verify cross-account separation, ciphertext storage, legacy migration and reconnect sync. This is browser-level evidence, not a penetration test or browser-profile theft assessment. |
| Payments, shipping, delivery, chat, notification and Annie parity | `web-next/app/workspace.tsx`, corresponding Flask API routes | UI and request paths exist. The current 24-test browser suite does not exercise every mutation/negative path or compare every screen and business invariant against the native Android implementation. **Still open:** screen-by-screen parity matrix with identical input/output cases and edge-case assertions for payment verification/void, freight rate partial failure, batch lock/arrival reversal, delivery proof/authorization, chat media expiry and notification routing. |
| API contract and business-rule source of truth | `app/api.py`, `app/services/`, backend tests | Flask remains the authoritative business backend; latest backend suite passed 116 tests. This does not establish parity for untested web-only UI branches or every endpoint role. |

### Exact automated evidence on the audited head

- GitHub Actions CI pull-request run **49025171283**, head SHA `a3da00e1bc4cca1d03b2e85cd640c908d252e344`: all three jobs passed — `web-next`, `mobile`, and `backend`.
- Web job **150795972959**: strict TypeScript/static export steps completed and Playwright reported **24 passed**.
- Backend job **150795973222**: pytest reported **116 passed, 14 warnings**; app factory/health and web routing smoke checks also passed.
- The separate Native Android validation run **49025171273** on the same head failed: `SettingsAndStaffComposeJvmTest.settingsScreenShowsBusinessProfileNotificationAndAppearanceControls`; 63 Android unit tests completed, 1 failed. This is not a Milestone 3 web test failure, but it means the branch-wide native validation is not green and must be fixed in the Android workstream.
- These results are tied to the exact head above. They are not evidence of production deployment, manual screen-reader testing, real-device testing or a completed native-vs-web visual/behavioral parity review.

### Historical Milestone 3 gate decision — audited head `a3da00e`

This was the gate decision at the earlier audit head. The current evidence and updated gate decision are recorded below.

**Milestone 3 remained IN PROGRESS at that historical head.** Source presence and current automated baseline are reconciled above; the following acceptance work is still required and must not be checked off by inference:

1. Exhaustive backend authorization matrix for all sensitive endpoints, including cross-account and attachment/media cases; add missing negative tests.
2. Dedicated browser 403 handling regression and tests for sensitive data not being rendered to staff after forbidden responses.
3. Full attachment/upload/download authorization, content validation and expiry/revocation tests.
4. Complete accessibility keyboard/focus, zoom/text scaling, contrast and screen-reader acceptance across all dialogs and operational states.
5. Screen-by-screen Android-to-web parity evidence for the listed business-critical workflows and failure paths.
6. Resolve the separate Android validation failure before declaring the overall migration branch green.

No production deployment, main-branch change, merge, APK build or device/emulator test was performed as part of this audit.


## Updated verification — 12 December 2026

This section supersedes the earlier `a3da00e` evidence for current branch status. It is reconciled against source and automated runs on implementation branch `native-android-migration`, head `c0651a2f02513773dae9b5dbfe49e668f4d15878`.

### Exact automated evidence

- GitHub Actions CI pull-request run **49032762148** on head `c0651a2`: **success** for all three jobs — `backend`, `web-next` and `mobile`.
- Backend job **150820415202**: **124 passed, 28 warnings**; application factory, health check, request correlation and Flask/web routing smoke checks passed.
- Web job **150820415019**: strict TypeScript check and static export passed; Playwright reported **30 passed**.
- Mobile CI job **150820415182**: Flutter analysis, Flutter tests, architecture tests, synchronization reliability tests and Flutter Web compilation passed. The manual-only Android APK build and APK platform verification steps were **skipped**.
- Native Android validation run **49032762159** on the same head: **success** for both Shared and Android unit tests and Compose/API instrumentation test-source compilation. The instrumentation job compiles test sources only; it does not package an APK or launch an emulator.
- The earlier native Settings JVM failure was isolated to test synchronization. The test now waits for both initial API requests and Compose idle before scrolling to the loaded settings section; the latest native validation passed.
- No production deployment, merge to `main`, manual APK build, emulator run or physical-device test was performed.

### Security and authorization evidence added since the earlier audit

- Backend role tests cover the enumerated admin-only reads and mutations, internal product-cost redaction, staff self-escalation attempts, cross-user profile edits, private Annie access and protected media/document routes.
- Chat authorization tests prove staff cannot edit or delete another staff member's message.
- Chat media tests cover invalid image/audio payloads, unsupported audio types, no persistence of rejected uploads, message-bound signed audio URLs, expiry, revocation when the issuing account is disabled, and rejection of media predating the account.
- Notification diagnostic tests prove device and outbox error details are scoped to the authenticated staff account.
- The browser 403 regression verifies the authenticated session is retained, the administrator error is shown, and a sensitive record included in the forbidden response is not rendered.
- These tests substantially expand the sensitive-route matrix. They do not claim that every API route has undergone a formal penetration test.

### Accessibility evidence added since the earlier audit

- Axe scans cover the login screen, dashboard, staff operational tabs and administrator-only tabs against WCAG 2.1 A/AA rules.
- Responsive overflow checks cover **320px, 375px, 768px and 1440px** layouts on the selected operational views.
- Keyboard navigation tests verify named navigation landmarks, keyboard activation, focus movement and `aria-current="page"` updates.
- The workspace navigation landmarks now have distinct accessible names; decorative navigation icons are hidden from the accessibility tree.
- Dynamic error and success feedback use alert/status semantics in the workspace source.
- The 320px reflow test is useful evidence for narrow layouts and approximates the CSS viewport width associated with 400% zoom on a 1280px-wide screen. It is **not** a substitute for manually checking actual browser zoom or operating-system text scaling.

### Workflow parity evidence added since the earlier audit

- Payment ledger browser coverage verifies the first-payment threshold is displayed, recording is disabled until transfer verification is affirmed, and payment voiding sends a correction reason.
- Freight-rate browser coverage verifies a partial failure reports only the rate confirmed by the server and does not claim later rates were saved.
- Shipment-batch browser coverage verifies arrival and reversal call the respective server transitions and reflect the returned state.
- Delivery browser coverage verifies a Delivered transition is not submitted until recipient name and proof reference are supplied.
- Existing browser tests continue to cover sale entry, profile endpoint selection, pagination/search, offline account separation and reconnect sync, and eligible batch selection beyond 500 sales.
- Backend tests remain the authority for server-side business rules; mocked browser tests verify the web client's request and failure-handling behavior rather than replacing backend contract tests.

### Remaining acceptance that automation cannot honestly certify

1. A human screen-reader pass with an actual assistive technology (for example NVDA, VoiceOver or TalkBack), including reading order, dynamic announcements, tables and attachment controls.
2. Manual 200%/400% browser zoom and operating-system text-scaling review across all dialogs, tables, forms and attachment states.
3. Final screen-by-screen visual and interaction comparison against the accepted native Android implementation, including any workflow not covered by the automated parity cases.
4. Final real-device acceptance remains deferred until all milestones are complete, as requested.

### Updated gate decision

**Automated Milestone 3 security, authorization, accessibility and workflow-parity checks are green on head `c0651a2`. Milestone 3 remains IN PROGRESS only for the explicitly listed human assistive-technology, zoom/text-scaling and final visual-parity acceptance.** Do not mark those manual items complete from CI evidence.

`main` remains untouched. No merge, production deployment, APK build, emulator or device test has been performed.
