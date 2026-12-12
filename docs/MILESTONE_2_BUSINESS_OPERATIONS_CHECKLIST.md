# OmaSales Milestone 2 — Android business operations

Status: **IN PROGRESS — implementation present; release validation not yet accepted**  
Implementation branch: `native-android-migration`  
Production branch: `main` (unchanged)  
Production Flutter app and production database remain untouched.

Milestone 2 extends the native Android foundation with payments, shipping, delivery, team communication/Annie and offline synchronisation. iOS/iPhone (out of scope) implementation and validation have been removed from scope. A checked implementation item means source code and API wiring are present; it does **not** mean the workflow has passed isolated staging (out of scope)/device acceptance. All validation gates remain open until the actual CI and isolated staging (out of scope) evidence is recorded.

## 2A. Payments and financial records

### Implementation
- [x] Authenticated native API methods for sale payment ledger, verified payment recording and administrator payment voiding.
- [x] Sale-detail payment ledger showing server-derived sale total, verified paid amount, outstanding balance, payment stages, transaction reference and session ID.
- [x] Explicit bank-transfer verification confirmation before recording.
- [x] Financial writes remain online-only and respect the production read-only guard.
- [x] Administrator correction/void requires a reason; server audit history is retained.
- [x] Server-generated order receipt PDF and per-payment receipt PNG download/open flows are wired in the native Android client.
- [x] Backend receipt routes include PDF, PNG/JPG, receipt data and individual verified-payment receipts.

### Validation still required
- [ ] Android payment API contract tests pass on the current branch head.
- [ ] Staging acceptance: duplicate reference/session, minimum payment, overpayment, maximum three active stages, void reason and audit history.
- [ ] Verify receipt permissions, totals, payment history, outstanding balance, file download and print/share behavior against isolated staging (out of scope).
- [ ] Confirm the iPhone (out of scope) client exposes the same approved payment and receipt workflows end-to-end.

Financial rules that must remain server-authoritative:
- Pay Small Small applies only to preorder sales.
- First payment minimum is supplier cost plus packing cost, rounded to the nearest ₦1,000; freight is excluded because shipping is paid separately on arrival.
- No more than three active payment stages (first payment plus up to two further settlements).
- Reject amounts above the outstanding product balance.
- Reject duplicate transaction references and duplicate session IDs.
- Incorrect records are voided with an administrator reason and audit history; never delete payment history.

## 2B. Shipping rates, batches and arrival

### Implementation
- [x] Native monthly sea and air rate views and administrator-gated rate creation.
- [x] Air rate categories are Normal & Sensitive Air (one rate) and Express Air (separate rate).
- [x] Create shipment batches from eligible unassigned preorder sales.
- [x] Capture shared-space discount approval per eligible sale-item/product line at batch creation.
- [x] Native UI treats created manifests as locked; only unassigned eligible sales are selectable for new batches.
- [x] Mark arrival and undo arrival are wired to server endpoints with stable operation IDs.
- [x] Batch detail shows actual freight, product balance, shipping-payment confirmation, 35-day reminders and arrival notices.
- [x] Reminder and WhatsApp copy/open actions are present.
- [x] Native arrival action checks that the applicable Air rate exists before arrival can be recorded.
- [x] Native iPhone (out of scope) batch creation supports Sea, Normal & Sensitive Air and Express Air; arrival reversal is administrator-gated and blocked after shipping settlement or delivery assignment.

### Validation still required
- [ ] Android shipping API contract tests pass on the current branch head.
- [ ] Staging acceptance confirms backend rejects adding sales after batch creation and enforces administrator rate changes.
- [ ] Verify actual arrival-month rates, freight calculations, per-item discount application, original/discounted amount preservation and duplicate-discount prevention.
- [ ] Verify reminder eligibility after 35 days and demurrage from day 6 (five days to pay).
- [ ] Verify arrival reversal permissions and its effects on shipping settlement and notifications.
- [ ] Confirm iPhone (out of scope) shipping rate, batch, discount, arrival and reminder workflows end-to-end.

Shipping rules:
- Shared-space discount belongs to each eligible preorder sale item, not the whole sale or batch. Capture the approved percentage at batch creation and apply it once to that item's actual arrival-month volume freight only. Packing and other customers' goods remain undiscounted.
- Sea freight = CBM × monthly sea rate + actual weight × packing rate.
- Air freight = volumetric kg × monthly air rate + actual weight × packing rate.
- Use server-calculated rates and totals; clients must not overwrite financial calculations.
- Default sea rate and packing rate are server-side fallback rules; do not invent a client-side Air default.

## 2C. Fulfilment and delivery

### Implementation
- [x] Native ready-for-delivery queue, delivery creation and delivery tracking views.
- [x] Native consolidation suggestions and selection checks require a shared shipment batch and matching normalized customer identity attributes.
- [x] Backend delivery service enforces same-batch consolidation; regression test added for cross-batch rejection.
- [x] Delivery status history and courier fields are displayed.
- [x] Server-generated delivery label PDF preparation/download/open flow is wired.
- [x] Native iPhone (out of scope) delivery status updates, courier/recipient/proof/failure fields, status history, and server-generated label share/print are implemented.
- [x] Delivery API mapping includes sale IDs and status history.

### Validation still required
- [x] Backend delivery batch-scope regression tests pass in the latest backend CI run (57 tests passed).
- [ ] Android delivery API contract and UI tests pass on the current branch head.
- [ ] Staging acceptance: unsettled sale rejection, same-batch consolidation, cross-batch rejection, duplicate assignment prevention, courier updates and delivery completion.
- [ ] Verify customer notification behavior and server-generated label contents/print layout.
- [ ] Confirm iPhone (out of scope) delivery workflow end-to-end.

## 2D. Annie and team communication

### Implementation
- [x] Native Android  (out of scope) team chat message list, polling, pagination, replies, edit/delete, reactions and photo/voice attachment API wiring.
- [x] @Annie mention detection and local reply routing.
- [x] Permission-filtered business context is requested from Oma's API; local prompt explicitly limits Annie to the supplied snapshot and prohibits claiming writes or disclosing admin-only figures to staff.
- [x] Deterministic server-side Annie fallback is called when local inference is unavailable or fails; no paid external model provider or web search is added to the native client.
- [x] Operations → Resources page supports optional Annie model download, pause and resume.
- [x] Model download uses HTTP Range resume, private app storage, minimum-size/header checks and SHA-256 validation.
- [x] Native JNI/llama.cpp build integration and a runtime library smoke test are present.
- [x] Chat API contract tests are present.
- [x] iPhone (out of scope) @Annie messages use Oma's deterministic server-side business rules; this path does not call a paid external model provider or web search.
Scope note: the downloadable GGUF on-device inference runtime is Android-specific in this milestone; the iPhone (out of scope) client uses the same server-side deterministic Annie rules, with no paid external model provider or web search.

### Validation still required
- [ ] Verify actual model download/resume/checksum with the pinned model artifact on a real Android device and a weak/interrupted network.
- [ ] Verify JNI library loads and generates a real answer on arm64 Android; emulator smoke test alone is not sufficient.
- [ ] Verify server fallback posts exactly one answer when local inference is unavailable; verify duplicate suppression and mention permissions.
- [ ] Test chat pagination, polling, reply, edit/delete permissions, reactions, photo/audio uploads, playback and attachment expiry.
- [ ] Verify push token registration/rotation, notification permissions, shipment/chat/delivery routing, retries and duplicate suppression on Android  (out of scope).
- [ ] Confirm iPhone (out of scope) team chat and Annie behavior end-to-end.

## 2E. Offline queue and synchronisation

### Implementation
- [x] Encrypted device persistence for queued sales, account-scoped sync cursor and account-scoped change feed/cache.
- [x] Durable sale operation IDs and duplicate enqueue protection.
- [x] Retryable network failure handling and explicit conflict/account-mismatch states.
- [x] Paginated cursor sync and snapshot refresh.
- [x] WorkManager automatic sync scheduling and manual sync screen.
- [x] iPhone (out of scope) offline sale queue/cache is scoped to the signed-in staff account; cross-account queue details are hidden and sale operations remain bound to their original owner.
- [x] Sensitive financial and operational actions remain online-only.

### Validation still required
- [ ] Android offline API contract tests pass on the current branch head.
- [ ] Test process death, app restart, airplane mode, reconnect, repeated retries, stale cursors and conflicting server edits.
- [ ] Verify account switching cannot expose or replay another staff member's queued sales, snapshot or change feed.
- [ ] Verify iPhone (out of scope) protected cache and queue ownership across sign-out/sign-in and process restart.
- [ ] Verify duplicate replay is rejected safely by the backend using the same operation ID.

Only sale creation is queued offline. Payment verification, payment voids, shipment transitions and delivery status changes remain online-only unless a dedicated server idempotency contract is added.

## 2F. Native iPhone (out of scope) app

### Implementation
- [x] SwiftUI app source and XcodeGen project specification.
- [x] iOS deployment target 17.0 and adaptive iPhone (out of scope)/iPad target family.
- [x] Native secure token/biometric sign-in, role-aware navigation and business screens.
- [x] Sales, products, shipping, delivery, chat, reports, profile/settings and offline queue source views.
- [x] Receipt share/print source flow and server-generated receipt API wiring.
- [x] Push notification registration/routing, including persistence of actionable notification payloads across sign-in.
- [x] Biometric credential invalidation handling requires password sign-in and re-enrollment.
- [x] Staff-account scoping for local cache and queued sales.
- [x] iPhone (out of scope) shipping/delivery writes persist stable idempotency IDs in Keychain across retries and process restarts.
- [x] iPhone (out of scope) delivery consolidation UI enforces the same-batch and matching-customer rules before submission.
- [x] Implement the same approved payment, shipping, fulfilment, chat and offline workflows in the iPhone (out of scope) source.

### Validation still required
- [ ] XcodeGen project generation succeeds on CI.
- [ ] iOS simulator build and unit tests pass on the current branch head.
- [ ] Review Swift concurrency, notification routing, Keychain and cache/queue lifecycle on simulator.
- [ ] Physical iPhone (out of scope) acceptance remains a separate release gate.
- [ ] Confirm payment, shipping, delivery, chat and Annie workflows match the approved Android/server behavior.

## Release and safety gates

- [ ] Android shared/unit tests pass on the final Milestone 2 commit.
- [ ] Android Compose/API instrumentation tests pass on the final Milestone 2 commit.
- [ ] iOS simulator build and tests pass on the final Milestone 2 commit.
- [x] Backend payment, shipping, delivery and Annie regression tests pass (latest backend CI: 57 passed).
- [ ] Staging end-to-end financial and shipping regression tests pass.
- [x] Production API remains read-only from preview clients by default (native Android/iOS write guards and backend access checks reviewed).
- [x] No production schema migration or production write was made during this milestone implementation.
- [x] All Flutter and native APK-producing steps are manual-only (`workflow_dispatch`); automatic CI runs tests/analysis/web build but skips APK compilation.
- [ ] No Milestone 2 completion claim until every required implementation, CI, isolated staging (out of scope) and device acceptance gate is complete.

## Current implementation note

The source branch contains native implementations for the principal Android business-operation screens, payment and receipt API wiring, shipping batches and per-item shared-space discounts, delivery tracking, team chat and Annie resource management, offline sale synchronisation, and a SwiftUI iPhone (out of scope) client. The remaining work is not merely checklist cleanup: all unchecked validation and parity items above must be completed and evidenced before Milestone 2 can be accepted. Production `main`, the live Flutter app and the production database are not the implementation target.
