# OmaSales Milestone 2 — Android business operations

Status: **IN PROGRESS — implementation exists; regression and acceptance evidence remains open**  
Implementation branch: `native-android-migration`  
Production branch: `main` (unchanged). Production app/database remain untouched.

## 2A. Payments and financial records

### Implemented in source
- [x] Authenticated native payment ledger, verified payment recording and administrator payment void APIs.
- [x] Sale-detail ledger displays server-derived total, verified paid amount, outstanding balance, stages, reference and session ID.
- [x] Explicit transfer-verification confirmation; financial mutations remain online-only and respect the production read-only guard.
- [x] Administrator correction requires a reason and preserves audit history.
- [x] Server-generated order receipt PDF and per-payment receipt PNG download/open flows.

### Regression evidence still required
- [x] Backend unit coverage for first-payment minimum, stock-sale exclusion, voided-payment totals, receipt eligibility and 35-day reminder calculations exists.
- [x] Route-level coverage verifies duplicate reference/session handling, same-sale idempotent replay, cross-sale duplicate rejection, overpayment, amount precision, three-stage cap and staff void denial (`tests/test_payments.py`).
- [ ] Native payment API contract tests must pass on the final branch head; current instrumentation tests are compiled but not executed.

Server-authoritative invariants:
- Pay Small Small applies only to preorder sales.
- First payment minimum is supplier cost plus packing cost, rounded to the nearest ₦1,000; freight is excluded.
- Maximum three active payment stages. Reject overpayment and duplicate transaction references/session IDs.
- Incorrect entries are voided with an administrator reason and audit history; never delete payment history.

## 2B. Shipping rates, batches and arrival

### Implemented in source
- [x] Native monthly sea/air rate views and administrator-gated rate creation.
- [x] Normal & Sensitive Air share one rate; Express Air has a separate rate.
- [x] Batch creation from eligible unassigned preorder sales; the manifest is locked at creation.
- [x] Per-item shared-space approval percentage is captured at batch creation.
- [x] Arrival and reversal use stable operation IDs; batch details show actual freight, balances, reminders and arrival notices.
- [x] Reminder and WhatsApp copy/open actions; Air arrival requires the applicable month’s rate.

### Regression evidence still required
- [x] Existing backend tests cover sea/air discount formula boundaries in the core cases and transactional arrival/reversal behavior.
- [x] Route/service coverage verifies missing/unknown/invalid discount keys, 0%/100% boundaries, ineligible items, multiple customers, duplicate arrival replay, missing arrival-month rate, locked-manifest add/remove, and reversal after settlement/delivery (`tests/test_shared_space_shipping.py`, `tests/test_payments.py`).
- [ ] Verify reminder boundary at day 34/day 35 and demurrage day 5/day 6.
- [ ] Native shipping API contract tests must pass on the final branch head; instrumentation source is not execution evidence.

Business rules:
- Shared-space discount belongs to each eligible preorder sale item, not the whole sale or batch. Capture the approved percentage at batch creation and apply it once to that item's actual arrival-month volume freight only. Packing and other customers' goods remain undiscounted.
- Sea freight = CBM × monthly sea rate + actual weight × packing rate. Air freight = volumetric kg × monthly air rate + actual weight × packing rate.
- Server-calculated rates/totals remain authoritative. No client-side Air default is permitted.
- Batch creation locks the manifest; sales cannot be added or removed after departure.
- Customer reminders become due after 35 days; demurrage starts on day 6 after five days to pay.

## 2C. Fulfilment and delivery

### Implemented in source
- [x] Native ready-for-delivery queue, delivery creation, tracking and status history.
- [x] Consolidation suggestions require a shared batch and matching normalized customer identity.
- [x] Backend service rejects cross-batch and unbatched consolidation.
- [x] Delivery completion requires recipient name and proof-of-delivery reference.
- [x] Server-generated delivery-label PDF preparation/download/open flow.

### Regression evidence still required
- [x] Backend tests cover same-batch consolidation, cross-batch rejection and delivery-completion proof requirements.
- [x] Coverage verifies duplicate delivery creation replay, repeated status-transition history suppression, staff denial of admin-only mutations, proof-of-delivery validation and delivery-related notification enqueue (`tests/test_payments.py`, `tests/test_api_permissions.py`, `tests/test_delivery_batch_scope.py`, `tests/test_push_notifications.py`).
- [ ] Add/verify failed-delivery reason validation and server-generated delivery-label content/authorization cases.
- [ ] Native delivery API contract tests and UI test sources must be checked against the final head; instrumentation tests have not run on a device.

## 2D. Annie, team chat and push notifications

### Implemented in source
- [x] Native chat list, polling/pagination, replies, edit/delete, reactions and photo/voice attachment API wiring.
- [x] `@Annie` mention detection and local answer routing, with permission-filtered server business context.
- [x] Deterministic server-side fallback; no paid external model provider or web search is introduced.
- [x] Optional Annie model resource download supports pause/resume, private app storage, minimum-size/header checks and SHA-256 validation.
- [x] JNI/llama.cpp integration and native runtime smoke-test source are present.
- [x] Push registration/unregistration, token refresh, notification channels and shipment/chat/delivery intent routing are implemented.

### Regression evidence still required
- [x] Backend tests cover Annie mention parsing, role-filtered business answers, scheduled reminder idempotency foundations and push device ownership/outbox behavior.
- [x] Backend coverage verifies duplicate Annie task delivery produces one reply, deleted/inactive asker handling, durable reply when push enqueue fails, staff/admin data boundaries and repeated scheduler idempotency (`tests/test_annie.py`).
- [x] Backend coverage verifies authenticated token registration/ownership updates, owner-scoped unregister, transient retry/attempt limits, disabled-device handling and notification deep-link routing (`tests/test_push_notifications.py`).
- [ ] Add/verify explicit FCM token-rotation lifecycle and duplicate outbox suppression under concurrent/repeated enqueue.
- [ ] Native chat/Annie/push API contract tests must pass on the final branch head; the instrumentation workflow currently compiles, not executes, these tests.
- [ ] Model download/resume/checksum and real on-device arm64 inference remain physical-device acceptance checks after the three milestone gates; no emulator run is planned.

## 2E. Offline queue and synchronisation

### Implemented in source
- [x] Encrypted device persistence for queued unpaid sales; stable operation IDs and duplicate enqueue protection.
- [x] Staff-account-scoped sync cursors, change feeds, snapshots and queued sale ownership.
- [x] Retryable network handling, conflict/account-mismatch states, paginated change-feed sync and WorkManager scheduling.
- [x] Financial, shipment and delivery mutations remain online-only.
- [x] Fixed account isolation: Android snapshots now use per-account encrypted keys; duplicate operation IDs are unique within an account rather than globally.

### Regression evidence still required
- [x] Android JVM tests verify per-account snapshots, account-scoped duplicate operation IDs, account mismatch protection, cursor/change-feed isolation, replay validation and retry behavior (`NativeOfflineStoreJvmTest`).
- [ ] Verify Android Keystore-backed encrypted persistence and process-restart durability on a supported Android execution path; the current JVM adapter bypasses the real Keystore, and instrumentation sources are compiled but not executed.
- [ ] Verify process restart, queue durability, network reconnect, repeated retry, stale cursor, 401/403, 409/business validation, 5xx and partial change-feed failures.
- [ ] Verify backend replay idempotency for the same operation ID and that account switching never sends another staff member's queued sale.

Only unpaid sale creation is queued offline. Payment verification/void, shipment transitions and delivery status changes remain online-only.

## Release and safety gates
- [x] No production schema migration or production write was made for this milestone implementation.
- [x] Automatic CI compiles Android test sources without packaging the app or instrumentation APKs. The separate manual workflow is the only APK-producing workflow.
- [ ] Backend and Android shared/JVM regression suites pass on the final Milestone 2 branch head.
- [ ] Required Android instrumentation test coverage is compiled and the supported no-emulator execution/evidence path is documented; compilation alone is not a passing test.
- [ ] Payment, shipping, delivery, Annie, push and offline edge-case inventories are reconciled to tests and source.
- [ ] No Milestone 2 completion claim until all applicable implementation and automated evidence gates pass.

## Explicit exclusions
- iOS/iPhone targets and builds are removed from this project scope.
- Staging environments, credentials, workflows and tests are excluded.
- Android emulators/simulators are excluded. Automated JVM/backend/web tests remain required.
- The manual Android APK build occurs only after Milestones 1, 2 and 3 are complete.

## Current evidence note — 12 December 2026
- Latest previously verified baseline on commit `00f957a`: backend suite 81 passed; web Playwright suite 23 passed; Android shared/JVM tests passed. The Android validation job also packaged instrumentation and a transient debug app APK because `assembleDebug` was a dependency; that automatic app packaging violated the requested sequence and has now been removed. These results do not validate later commits.
- The current branch has new Android and web offline-account-isolation changes. Their new CI runs must pass against the final branch head before this checklist can be closed.
- No manual APK has been built, no emulator has been used, and no production branch/deployment change has been made.