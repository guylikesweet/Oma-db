# OmaSales Milestone 2 — business operations and iPhone

Status: **IN PROGRESS**  
Implementation branch: `milestone-2-business-operations`  
Base: `native-android-migration`  
Production Flutter, `main`, and the production database remain untouched.

Milestone 2 extends the native foundation with the business workflows deliberately deferred from Milestone 1. It also delivers the first SwiftUI iPhone client, sharing business validation and data contracts with the Android implementation where practical.

## Delivery sequence

### 2A. Payments and financial records
- [x] Add authenticated native API methods for sale payment ledger, verified payment recording and admin payment voiding.
- [x] Add a sale-detail payment ledger showing server-derived total, verified paid amount, outstanding balance, minimum first payment, payment stages, transaction reference and session ID.
- [x] Require explicit bank-transfer verification confirmation before recording.
- [x] Keep financial writes online-only and respect the production read-only guard.
- [x] Provide admin correction with a mandatory reason; retain the server's audit trail.
- [ ] Automated emulator/API contract tests pass on the Milestone 2 branch.
- [ ] Verify payment UI on a staging account and test duplicate reference/session, minimum, overpayment, 3-stage cap and void cases.
- [ ] Add server-generated customer payment receipt / receipt history and print/share workflow. Do not substitute a client-generated receipt for the server's financial record.

Financial rules that must remain server-authoritative:
- Pay Small Small applies only to preorder sales.
- First payment minimum is supplier cost plus packing cost, rounded to the nearest ₦1,000; freight is excluded because shipping is paid separately on arrival.
- No more than three active payment stages (first payment plus up to two further settlements).
- Reject amounts above the outstanding product balance.
- Reject duplicate transaction references and duplicate session IDs.
- Incorrect records are voided with an admin reason and audit history; never delete payment history.

### 2B. Shipping rates, batches and arrival
- [ ] Native monthly sea, air and packing rate management with admin authorization.
- [ ] Respect the backend's exact supported air-rate types; never invent or merge rate categories.
- [ ] Create shipment batches from selected eligible sales and capture shared-space discount approvals per sale item at batch creation.
- [ ] Lock shipment contents after creation; do not allow later additions to a departed/created batch.
- [ ] Preserve each eligible item's original and discounted freight amounts; apply a discount once to the eligible item's actual arrival-month volume freight only.
- [ ] Display batch manifests, payment reminders, arrival notices and reversible arrival actions only where server-authorized.
- [ ] Preserve 35-day payment reminders and demurrage from day 6.
- [ ] Test sea/air freight calculations and monthly rate changes against server calculations.

### 2C. Fulfilment and delivery
- [ ] Ready-for-delivery queue, delivery creation and consolidated delivery suggestions.
- [ ] Normalize customer phone numbers and consolidate only within the same shipment batch.
- [ ] Courier assignment, status timeline, customer notification and delivery completion.
- [ ] Server-generated labels/receipts where the backend provides them; native print/share handling.
- [ ] Test that a sale cannot be assigned to more than one delivery and that readiness/settlement rules remain server-enforced.

### 2D. Annie and team communication
- [ ] Native team chat with polling/realtime strategy, mentions, replies, reactions, edit/delete permissions and attachments.
- [ ] Voice notes and attachment expiry handling consistent with the server.
- [ ] Annie mention routing and deterministic business-knowledge answers from the server; do not add paid external model calls or web search.
- [ ] Push registration, notification routing, shipment-batch updates and customer reminders.
- [ ] Verify notification permissions, token rotation, retries and duplicate suppression.

### 2E. Offline queue and synchronisation
- [ ] Encrypted local persistence for the bootstrap snapshot and sync cursor.
- [ ] Durable operation queue with stable operation IDs, retry/backoff, explicit conflict state and sync status.
- [ ] Paginated cursor sync with safe handling of deleted/updated entities.
- [ ] Queue only operations whose server contract is idempotent and safe to replay. Bank-payment verification, payment voids, batch transitions and other financially/operationally sensitive actions must remain online-only unless a dedicated server idempotency contract is added.
- [ ] Test process death, app restart, airplane mode, reconnect, repeated retries, stale cursors and conflicting server edits.

### 2F. iPhone app
- [ ] Create native SwiftUI app target and iOS project structure.
- [ ] Share portable KMP validation/rules and documented API models; keep platform security/storage native.
- [ ] Secure token storage in Keychain, biometric sign-in, role-aware navigation and adaptive layouts.
- [ ] Implement the same approved payment, shipping, fulfilment, chat and offline workflows.
- [ ] Build and test on iOS simulator; physical iPhone acceptance remains a separate release gate.

## Release and safety gates
- [ ] Android unit, shared KMP, API contract and Compose emulator tests pass.
- [ ] iOS shared tests and simulator build pass.
- [ ] Staging end-to-end financial and shipping regression tests pass.
- [ ] Production API remains read-only from preview clients by default.
- [ ] No production schema migration or production write is made without an independently reviewed backend requirement.
- [ ] No Milestone 2 completion claim until every required workflow is implemented and tested.

## Current implementation note

The first 2A slice has been added to the native Android branch: authenticated sale payment ledger reads, verified bank-transfer recording, admin void requests, a sale-detail payment panel and API contract instrumentation tests. Server-side payment rules remain authoritative. The branch's validation workflow now includes the Milestone 2 branch so subsequent commits receive CI. The emulator run for Milestone 1 is still independently tracked on `native-android-migration`.
