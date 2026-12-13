# OmaSales Native Upgrade — Stage 1 Feature-Parity Audit

**Audit date:** 2026-12-13  
**Reference branch:** `main` (working Flutter app)  
**Audited branch:** `native-android-migration`  
**Audited native commit:** `800d13c2bb1bb9fecd9f54d4fee8c9719b82ed0e`  
**Flutter reference commit:** `55f999e2cfbfcc1fa1d8edcc2f44c8050abd2c9d`

## 1. Executive finding

The native app has a substantial working foundation. It is not a blank prototype: it already contains live API-backed login, dashboard, sales, product/inventory, payment ledger, shipping batches, delivery management, order-progress controls, reports, settings/staff, team chat, offline sales queueing, push registration, and resumable Annie resources.

However, **feature parity and operational usability are not yet complete**. Several important Flutter capabilities are missing or only partially represented in the native app. Some are especially important because they affect the user's existing business rules, not merely presentation.

The most important confirmed gaps are:

1. Native sale creation does not send the per-item `shared_space_eligible` flag that the Flutter sale form sends. As a result, the native flow cannot mark a preorder line as eligible for the shared-space discount, even though the native shipping batch screen supports entering per-item discount percentages.
2. The native sale detail does not expose the Flutter-equivalent receipt workflow. The native payment ledger offers “Save and open” PDF/PNG actions, but the sale detail does not present obvious Print and Share actions; the Flutter receipt workflow supports PNG, JPG and PDF, preview, share and print.
3. Team Chat is buried inside Operations. There is no app-wide floating chat launcher in the native UI. The requested retractable button behaviour is a new explicit acceptance requirement: normal floating position → retract sideways during page scrolling leaving the icon peeking out → tap to restore → tap again to open the chat bubble.
4. Shipping, deliveries, chat, offline sync and Annie resource downloads are nested inside one Operations destination. Shipping itself is a long vertically scrolling screen containing rates, batch creation, manifests, reminders and arrival notices.
5. Native offline queueing is materially narrower than Flutter's queue. Native has a secure queued-sale path; Flutter's repository also queues stock adjustments, batch operations, sale status/payment changes, shipping settlement, delivery creation/status and shipping-record mutations.
6. Native has no private Annie PA screen/API workflow, no courier-rate management UI, and no Clear Test Data administration page.
7. The native app does not use the supplied full company logo. Flutter assets include `mobile/assets/images/logo.png`; native UI uses a text-built “OMA SALES” identity and an “O” tile. No matching full logo asset is present in native Android resources.
8. Native navigation still uses text glyphs (`⌂`, `₦`, `▦`, `↗`, `▤`, `•••`) rather than the illustrative icon system requested.
9. The native UI is still heavily concentrated in `MainActivity.kt` (1,617 lines); the current feature pages are not yet separated into maintainable feature modules.

**Conclusion:** Stage 1 is complete as an audit. The native app is a credible foundation, but the next stages must close the critical business parity gaps before the redesign can be considered release-ready.

## 2. Audit baseline and branch safety

The repository currently has exactly two branches:

- `main` — `55f999e2cfbfcc1fa1d8edcc2f44c8050abd2c9d`
- `native-android-migration` — `800d13c2bb1bb9fecd9f54d4fee8c9719b82ed0e`

The principal Flutter reference files match between the two branches at the time of audit:

| Flutter file | Blob SHA on both branches |
|---|---|
| `mobile/lib/main.dart` | `59b221c2c2323343659f35de0d6c2030a4842d25` |
| `mobile/lib/full_features.dart` | `4d6f3901ebfe335eb4cbc18f922605e8c6c4b803` |
| `mobile/lib/new_sale_page.dart` | `39e5c6324432f83fce57d925546feb96c47a12f9` |
| `mobile/lib/chat_page.dart` | `9ec4952b1209a7b092a1b80f6804283ff9e50d07` |
| `mobile/lib/data/sync_repository.dart` | `3a019ac7ef9ca51bc2e7bd9aa5b4486c3ffa9d13` |

`mobile/lib/data/api_client.dart` differs between branches. The native-migration copy adds secure push-token storage and previous-token forwarding; the remaining Flutter feature reference files listed above are identical. The working Flutter app on `main` remains the protected product reference for this upgrade.

Native Android application identity is `com.omagroup.salesapp.native`, with `minSdk = 34` (Android 14) and `targetSdk = 36`. This preserves a separate installation from the Flutter package `com.omagroup.salesapp`.

No Flutter production source was changed during this audit. No native application feature code was changed during this audit.

## 3. Feature-parity matrix

Status meanings:

- **Implemented:** a corresponding native workflow is present in source and has supporting tests or clear API wiring.
- **Partial:** some of the Flutter workflow exists, but important actions, breadth, navigation or resilience are missing.
- **Missing:** no corresponding native user-facing workflow was found.
- **Unverified:** source is present, but runtime behaviour still requires the deferred final device acceptance.

| Business area | Flutter reference | Native evidence | Status | Required upgrade |
|---|---|---|---|---|
| Authentication and session | Password login, server session validation, biometric login, six-hour inactivity handling | Login, biometric prompt, encrypted Android Keystore token/credential storage and session restoration | Partial | Restore Flutter's six-hour inactivity logout (no native equivalent was found in the audited native sources) and verify real process-death persistence at final runtime acceptance. |
| Dashboard | Sales, profit, low stock, pending shipments, shipping owed, batches, sync status and activity | Live dashboard, sales trend, journey counts, pending shipments, shipping owed, low stock, batches in transit and sync exceptions | Implemented | Improve visual hierarchy and direct shortcuts into the relevant workspaces. |
| Sales and POS | Preorder/stock sale creation, customer history, product selection, sale list/search/detail, statuses, payment history | Native sale form, search, customer history, product thumbnails, stock/preorder types, Pay Small Small, detail, status and payment ledger | Partial | Restore shared-space eligibility per preorder line; add prominent receipt actions; verify all sale failure/retry and offline paths. |
| Pay Small Small | Preorder-only payment type and verified instalment ledger | Native form offers Pay Small Small for preorder; payment ledger records verified transfer and supports audited voids | Implemented at source level | Keep backend authoritative; complete end-to-end UI regression for minimum, duplicate, overpayment and stage-cap failures. |
| Products and inventory | Product catalogue, photos, create/edit/delete, stock, adjustments, cost calculator and stock history | Native product screen supports photos, create/edit/delete, stock adjustments, cost calculator and stock history | Implemented | Improve image presentation and separate inventory workspace from catalogue navigation where useful. |
| Customers | Customer history and selection during sale creation | Customer history/selection is embedded in the native sale form | Partial | Provide a dedicated Customers workspace with search, customer history and balances; no independent customer-management page was found. |
| Stock workspace | Dedicated Flutter Stock destination and stock history | Stock adjustments and stock history are embedded in Products | Partial | Give inventory operations a clear destination or sub-workspace rather than hiding them inside Products. |
| Fulfilment Centre | Combined overview of batches, order progress and last-mile delivery | No equivalent unified native page; native has separate components nested under Operations | Missing | Build a useful overview/dispatch workspace only if it adds value beyond the dedicated Shipping and Deliveries pages. |
| Shipping batches | Create locked batches, inspect manifests, mark arrival/reverse arrival, reminders, arrival notices and settle shipping | Native `ShippingPage` supports batch creation, manifests, arrival/reversal, 35-day reminders, arrival notices and settlement | Partial | Move to a dedicated Shipping workspace; split batches, rates, reminders and arrivals into clear sections/pages; remove the long-scroll burden. |
| Shipping rates | Courier rates, monthly sea rates and monthly air rates with create/update/delete | Native page supports monthly sea, normal-air and express-air rate creation; no courier-rate management or equivalent full CRUD UI found | Partial | Restore courier rates and required monthly-rate management actions. Use the latest business labels **Normal Air** and **Express Air**; current UI says “Normal & Sensitive Air”. |
| Shared-space shipping discount | Per-line eligibility toggle on preorder items; discount percentage captured per eligible item at batch creation | Native batch screen supports per-item discount percentages, but native sale creation's `CartLine` and payload omit `shared_space_eligible` | **Critical partial** | Add the per-item eligibility control to native preorder sale lines and include the flag in the sale payload. Explain the user's manual eligibility check (the item must satisfy the user's stated 20% interior-space eligibility threshold before it is marked eligible). Do not invent automatic packed/interior-CBM measurement. |
| Delivery management | Ready orders, same-batch consolidation suggestions, create delivery, status history, labels | Native `DeliveryPage` supports ready orders, suggestions, create, status history and server-generated PDF labels | Implemented at source level | Give Deliveries a dedicated navigation destination and verify all transitions and proof/label failure paths. |
| Order journey | Separate journey page listing active orders and allowing milestone updates | Native exposes journey detail and manual milestone updates inside a sale detail | Partial | Restore a dedicated Order Journey workspace with searchable active orders and milestone visibility. |
| Reports | Sales, shipping and inventory reports | Native reports include report data, printing and CSV export | Implemented at source level | Improve report presentation and verify print/export on device at final acceptance. |
| Team Chat | Full team conversation, unread badge, replies, edits, deletion, reactions, attachments, voice, @mentions, user context, Annie sale shortcuts and global launcher | Native chat supports timeline pagination, replies, edits, deletion, reactions, photo and voice attachments, and @Annie business questions; it is only accessible through Operations | Partial | Add app-wide floating chat overlay and retractable edge-peek interaction; restore user @mention discovery/context, message navigation and Annie sale/receipt shortcuts where supported by Flutter. |
| Floating Team Chat | Flutter currently has a fixed global floating launcher and unread badge | No global launcher in native; native chat is an Operations tab | Missing / new acceptance requirement | Implement exact interaction: expanded FAB; on page scroll slide sideways until only the icon peeks out; first tap restores it; second tap opens a chat bubble without losing current page state. Keep unread badge and push deep links. |
| Private Annie PA | Separate private primary-admin conversation and send-to-team memo workflow | Native has team-chat Annie context/local reply and downloadable on-device resources; no private PA screen or private-message API wrapper found | Missing | Restore private primary-admin Annie chat and controlled send-to-team memo action. |
| Annie resources | Download, pause and resume on-device AI resources | Native resource page supports resumable download, pause and private local storage | Implemented at source level | Retain resumability and improve progress/error feedback. |
| Offline sales and sync | Local-first sales, local database snapshots, queued sales and multiple queued business mutations | Native has encrypted staff-scoped snapshots, queued sales, background worker and sync/conflict screen | Partial | Expand queue parity beyond sales; see Section 5. |
| Push notifications | Register/unregister, test notification, background handling and chat/batch/delivery routing | Native registers FCM token, forwards previous token on rotation, deduplicates notification IDs and routes batch/chat/delivery intents | Partial | Restore a test-push action/diagnostic parity and verify actual delivery and tap routing at final acceptance. |
| Account and profile | Profile photo, username/password, biometric protection | Native profile photo, username/password, biometric controls and encrypted credentials | Implemented at source level | Consolidate into a clear Account area and verify lifecycle/security behaviour. |
| Staff and administration | Users, role changes, account deletion, audit log, settings, protected test-data cleanup | Native staff creation, deactivate/reactivate, role change, password reset and audit history; company profile and settings | Partial | Decide and implement account deletion parity if still required; restore Clear Test Data only as a protected admin tool; include label/branding configuration parity. |
| Brand assets | Supplied Oma/Omabuy logo assets and established green/orange theme | Native uses text-built OMA/SALES branding; no `logo.png` reference or matching full-logo Android resource found | Missing | Integrate the actual repository logo and brand assets; preserve the existing green/orange identity. |
| Navigation and information architecture | Five primary Flutter destinations plus More Features and global chat | Six native destinations; Shipping, Deliveries, Team Chat, Offline and Resources are nested under Operations | Partial | Separate major workspaces, especially Shipping and Deliveries; reduce operational scrolling and make key tasks directly discoverable. |
| Visual language | Material icons, product photos, clear page groupings | Native bottom navigation uses text glyphs; several operations share one nested screen | Partial | Replace glyphs with consistent illustrative iconography and introduce a coherent high-end Oma design system. |
| Architecture | Flutter feature files, repositories, controllers and local database | Native Compose screens and API logic are concentrated in a 1,617-line `MainActivity.kt`; a small KMP shared module contains validators/pricing/phone helpers | Partial | Modularise by feature and keep server business rules authoritative; expand shared domain contracts deliberately rather than duplicating backend rules. |

## 4. Business rules checked against backend source and tests

The backend remains the source of truth. The following rules were confirmed in `app/services/` and the corresponding Python tests:

- **Pay Small Small:** preorder only. The first-payment minimum is supplier cost plus packing cost; shipping is excluded and charged separately after arrival. Tests cover supplier cost (not landed cost), packing, stock-sale minimum zero, duplicate references/session IDs, overpayment and payment-stage limits.
- **Stock sales:** must be paid at checkout and are not shipped in inbound preorder batches. Native sale validation and the shared Kotlin validator enforce paid stock sales.
- **Shipping calculation:** Sea freight uses CBM × the monthly sea rate plus actual-weight packing. Air freight uses volumetric kg × the monthly air rate plus actual-weight packing.
- **Shared-space discount:** eligibility and percentage are per individual sale item. Discount applies only to volume-based freight, not packing. The percentage is captured at batch creation, applied at arrival, and preserved as original cost plus discount. Tests cover eligible/ineligible lines, zero/100% boundaries, no negative credit, missing/invalid discounts, repeated arrival and reversal.
- **Eligibility measurement:** current backend data stores a manually supplied eligibility flag; it does not calculate the item's interior/packed CBM or the 20% suitability condition. The native form must let staff record the per-line decision explicitly and must not pretend to measure it automatically.
- **Batch locking:** the complete manifest is locked when the batch is created. Sales cannot be added or removed afterward. Arrival uses the rate for the arrival month. Arrival reversal is blocked after shipping settlement or delivery assignment.
- **Reminders and demurrage:** payment reminders become available 35 days after batch creation. Customers have five days after arrival to pay; demurrage begins on day 6 at ₦150 per piece per day. Customer reminders are consolidated by normalized phone within one batch, not across different batches.
- **Delivery:** consolidated courier deliveries must contain sales from the same shipment batch. A sale is ready for delivery only after its own shipping payment is settled; settlement does not unlock every sale in the batch.
- **Air-rate types:** backend rate logic supports Normal and Express. Current native UI wording “Normal & Sensitive Air” is inconsistent with the latest requested categories, which are Normal Air and Express Air.

These rules must be preserved during every UI or architecture change. Do not reimplement authoritative calculations in the UI.

## 5. Offline and sync parity detail

Flutter's `mobile/lib/data/sync_repository.dart` exposes queued operations for:

- Offline sale creation
- Stock adjustment
- Batch creation
- Batch sale mutations
- Batch arrival
- Sale status changes
- Payment-status changes
- Shipping settlement
- Delivery creation
- Delivery status changes
- Shipping record creation and updates

Native `NativeOfflineSync.kt` currently exposes a secure queue centred on `enqueueSale`, plus staff-scoped snapshots, change-feed cursor handling, conflict tracking and background work. The native UI's offline screen is correspondingly focused on queued sales.

**Required decision:** keep the server as the source of truth, but either implement safe queueing for the other business mutations or explicitly disable those actions offline with clear explanations. Do not silently report an operation as saved when it has not been durably queued.

## 6. Test evidence inventory and gaps

The native branch already contains JVM/Compose tests for login, navigation, accessibility contrast, API contracts, chat API contracts, delivery API contracts, offline account scoping/queue behaviour, payments, permissions, push-token registration/deduplication, shipping contracts, and staff/settings. Android instrumentation sources include login/navigation smoke tests, staff product-cost visibility, Annie runtime packaging, API/chat/delivery/offline/payment/shipping contract tests, and Android Keystore encryption/persistence tests.

Backend tests additionally cover shared-space discounts, locked manifests, arrival/reversal, 35-day reminder boundaries, payment minimums and duplicate detection, delivery batch scope, and idempotent business operations.

**Coverage gaps identified from the source inventory:**

- No native UI test was found for the shared-space eligibility toggle and its sale payload.
- No native UI test was found for the sale receipt Print/Share workflow or its loading/error states.
- No native UI test was found for a global/retractable chat launcher (the component does not yet exist).
- No native UI parity test was found for the complete shipping workspace, rates CRUD, journey list or private Annie PA.
- Existing contrast and navigation-label tests do not replace final TalkBack, text scaling, keyboard/focus, touch-target and real-device acceptance.
- Source tests were inventoried during this audit; this document does not claim that all test suites were rerun as part of Stage 1.

## 7. Prioritised work to carry into the upgrade stages

### P0 — business and user-facing parity blockers

1. Restore per-item shared-space eligibility in native preorder sale entry and payload.
2. Add visible sale-level receipt Print and Share actions with immediate, action-local progress, slow-operation messaging, timeout/error states and retry. Support the Flutter receipt formats where the server provides them.
3. Implement the app-wide retractable Team Chat launcher and chat bubble exactly as specified.
4. Promote Shipping and Deliveries to dedicated workspaces; split Shipping batches, rates, reminders and arrival notices so the user does not have to scroll through one long Operations screen.
5. Expand offline/sync parity or make unsupported offline mutations explicitly unavailable.
6. Integrate the supplied full company logo and replace text-glyph navigation with proper illustrative icons.
7. Normalize the air-rate labels to Normal Air and Express Air.

### P1 — missing workflows and usability

1. Restore private Annie PA and send-to-team memo workflow.
2. Restore courier-rate management.
3. Restore the full Order Journey workspace, rather than only per-sale journey details.
4. Add a Customers workspace and a clear Inventory/Stock workspace.
5. Restore admin-only Clear Test Data and any still-required delete-user/sale administration actions with the existing biometric/audit safeguards.
6. Restore test-push and chat diagnostics parity.
7. Improve chat mention discovery, user context, message navigation and Annie sale/receipt shortcuts.

### P2 — maintainability and polish

1. Break the large Compose activity into feature modules and shared UI components.
2. Establish the design system, illustration/icon language, loading/empty/error states and consistent page layouts.
3. Add focused Compose tests for every newly restored workflow.
4. Complete accessibility and final device acceptance only after the automated and source-level milestones are cleared.

## 8. Stage 1 exit checklist

- [x] Confirmed the two-branch baseline and audited the native migration head.
- [x] Compared key Flutter reference files against `main`.
- [x] Inventoried Flutter pages/actions and native pages/API wrappers.
- [x] Mapped implemented, partial and missing workflows.
- [x] Checked critical business rules against backend services and tests.
- [x] Identified high-priority parity, navigation, branding, receipt, chat and offline gaps.
- [x] Recorded test coverage and final runtime verification gaps.
- [x] Saved this audit on `native-android-migration` without changing production Flutter or native application code.

**Stage 1 result: COMPLETE.** Stage 2 can now use this audit as its acceptance baseline. Stage 1 completion does not mean the seven-stage upgrade or the deferred runtime/device acceptance is complete.
