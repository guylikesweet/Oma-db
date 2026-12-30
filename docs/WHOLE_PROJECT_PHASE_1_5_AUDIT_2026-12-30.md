# OmaSales whole-project audit against Phases 1–5

**Audit date:** 2026-12-30  
**Repository:** `guylikesweet/Oma-db`  
**Branch audited:** `main`  
**Commit audited:** `62a91bf193f84c9c71c8fd7275ea72b71669c317`  
**Scope:** Flask backend, SQLAlchemy models, Alembic migrations, API contracts, Flutter Android/Web client, Next.js staff workspace, financial and inventory services, offline sync, tests and CI.

## Executive conclusion

The project has substantial working functionality across all five phases. Phase 1 financial/inventory foundations and much of Phase 2 workflow consolidation are implemented with meaningful backend tests. Phase 3 has a durable offline queue, account scoping, rollback protection and sync tests, but offline coverage is deliberately partial. Phase 4 is **not complete**: a shared Material 3 theme exists, but the screen-by-screen UI audit remains unchecked and there is not yet broad evidence that all primary Flutter screens meet the design/accessibility/responsive gates. Phase 5 is **not release-complete**: backend and mobile CI passed on this commit, but the web CI job failed at static-export parity; signed release, physical-device acceptance and database restore rehearsal remain unverified.

This is a repository/code audit, not a live production database inspection. No production data, credentials or secrets were read or changed. No production deployment or migration was performed.

## Phase status at a glance

| Phase | Status | Evidence-based assessment |
|---|---|---|
| 1. Financial foundation and inventory costing | **Mostly implemented; targeted corrections required** | Stock purchases, landed-cost lots, FIFO COGS, capital/storage cutoff, payment minimum and profit ledger exist with regression tests. Shared-space approval rules have gaps and one UI/API validation mismatch. |
| 2. Workflow consolidation | **Mostly implemented** | Preorder/stock sales, custom preorder lines, batches, separate shipping settlement, delivery, mixed joint delivery, notifications, catalogue and reports are present. Some flows and cross-screen acceptance remain incomplete. |
| 3. Offline reliability | **Partially implemented, strong core** | Encrypted Android local DB, durable account-scoped queue, idempotency, retry/rollback, lifecycle/connectivity sync. Some operations remain online-only; physical offline tests are outstanding. |
| 4. UI modernisation | **Partially implemented** | Material 3 brand theme and loader exist. Full redesign and acceptance of primary screens is not evidenced; UI audit checklist is still entirely unchecked. |
| 5. Testing and production readiness | **Partially implemented; release blocked** | Backend/mobile jobs passed; web job failed static-export parity. Debug APK built, not a signed release acceptance. No verified production backup restore, device acceptance or rollback rehearsal. |

## Phase 1 — financial foundation and inventory costing

### Working

- Progressive stock procurement is represented by purchase, item, payment, expense, receipt, event and inventory-lot models.
- Stock received is not sellable until explicitly marked sale-ready. Damaged units are excluded from sale-ready quantity.
- Inventory lots snapshot supplier, allocated expenses, capital-locking, storage and landed costs.
- Stock sales consume FIFO inventory lots and store sale-item unit-cost snapshots; cancellation restores stock and lot quantities.
- Capital-locking and storage stop at each lot's sale-ready cutoff, including partial/staged readiness. Tests cover per-lot cutoffs and later payments not restarting cost accrual.
- Estimated expenses are excluded from landed cost and capital cash outflows until actualized/paid.
- Preorder shipping separates CBM/volumetric freight from actual-weight packing. Shared-space discount calculation discounts the volume component only, not weight.
- Pay Small Small is preorder-only. Server-side first-payment minimum is supplier cost plus packing and excludes freight. Payment entries are verified and voidable; voided entries do not count toward balances.
- Profit allocation is period-based, uses 50/30/20 splits, rounds while preserving the kobo remainder, blocks duplicate bucket disbursement, requires exact transfer amount and unique reference, and creates reversal adjustments for canceled/refunded/returned/deleted sales.
- Financial calculations use `Decimal` for core costing and allocation logic.

**Evidence:** `app/services/stock_costing.py`, `app/services/sales.py`, `app/services/payments.py`, `app/services/profit_allocations.py`, `app/services/shipment_batches.py`; `tests/test_stock_costing.py`, `tests/test_payments.py`, `tests/test_profit_allocations.py`, `tests/test_shared_space_shipping.py`.

### Partial or needs correction

1. **Shared-space approval policy is not fully represented.** The repository has a per-sale-item boolean `shared_space_eligible` and a per-item percentage, but no persisted approved interior/packed-usable-space percentage or validation that a larger item has at least 20% approved usable space. The smaller inserted-goods owner's full-CBM treatment is therefore not enforced as a first-class rule. A handler checkbox alone is not equivalent to the required approval calculation.
2. **Discount reason is not persisted or included as a reason in the customer notice.** The current arrival notice can show original freight and discount amount, but no reason field is present in the model/API/service search. The requirement that the notify action show the reduced amount **and reason** is incomplete.
3. **Shared-space percentage contract mismatch:** the Next.js batch form explicitly permits 0% or 10–40%, defaults each eligible line to 0%, and enables submit at 0%. The backend `validate_shared_space_discount_percent` rejects anything below 10%, including 0. Thus the web UI can submit a form the API rejects. Align the contract (either treat 0 as “no discount” on the server or disallow it in the UI and require an explicit 10–40% approval).
4. **Financial timing risk to review:** profit allocation eligibility is based on full product payment, while preorder profit can still contain estimated freight until the batch arrives. A period with a recorded disbursement is deliberately frozen by `prepare_period`; later profit changes do not rewrite that already-disbursed snapshot. This matches the current tests' snapshot semantics but can leave an allocation based on estimated rather than actual carrier cost. The owner should explicitly accept this policy or require a settlement/final-cost adjustment mechanism.
5. Purchase and lot summaries are server-calculated, but the broader project still needs a reconciliation test against a PostgreSQL-like database covering purchase outflows, lots, sale consumption, reversals, payments, freight and allocations together—not only isolated service tests.

### Missing or not proven

- Automated policy tests for the 20% usable-space eligibility threshold, inserted-goods full-CBM rule and required customer-facing discount reason.
- End-to-end financial reconciliation using representative multi-stage purchases, partial receipts, multiple funding sources, multiple lots, returned sales and already-dispensed allocations against a disposable PostgreSQL database.
- Evidence that all historical stock and sales records in the live database reconcile to the new cost-layer ledger. This audit did not inspect production data.

## Phase 2 — workflow consolidation

### Working

- One seven-area Flutter workspace is wired through `AppShell`; the main business areas include dashboard, sales, products, finance, fulfilment, tools and more.
- Preorder and stock sale paths are distinct. Stock sale checks and deducts available stock; preorder does not consume stock.
- Ad-hoc sourced preorder items can be entered with name, description, supplier cost, dimensions and actual weight without polluting the product catalogue. They can be mixed with catalogue items in one preorder. Backend tests verify snapshots and reject custom items on stock sales.
- Shipment batches are immutable after creation and calculate actual arrival freight using the relevant rate. Sea and air freight components are kept separate.
- Per-sale shipping settlement is separate from batch arrival and unlocks preorder delivery independently.
- Optional joint delivery supports mixed preorder and stock sales across different inbound batches, provided each sale is individually ready and recipient matching checks pass.
- Delivery parcels capture packed weight/dimensions, opened/sealed photos and server-generated collage; dispatch validates contact confirmation, photos, ETA and method/provider details.
- Courier tracking number is stored without requiring a tracking URL in the customer message. Return eligibility is exposed for a seven-day window.
- Catalogue models/API/PDF services and catalogue PDF retention migrations exist. Notifications, push outbox, team chat, Annie private messaging and local Annie assistant components exist.
- Payment reminders merge sales by normalized phone within the same shipment batch.

**Evidence:** `app/services/sales.py`, `app/services/shipment_batches.py`, `app/services/delivery.py`, `app/api.py`, `app/catalog_api.py`, `app/catalog_pdf_api.py`, relevant delivery/custom-item/catalogue/payment tests.

### Partial or needs correction

- The shared-space rule gaps and 0% UI/API mismatch described in Phase 1 also affect batch creation and customer notices.
- The repository contains both legacy Flask views and the Next.js web workspace. The classic entrypoint redirects to the web workspace, but the static export served by Flask is currently out of sync with the Next.js source (see Phase 5 CI failure).
- Several business operations remain intentionally online-only in Flutter (including supplier payments/stock intake edits and customer payment verification). These must be clearly surfaced as online-only, not implied to be available offline.
- The complete workflow still needs an integrated acceptance pass across sale creation → payment → batch → arrival → freight settlement → delivery preparation → dispatch → delivery/return → profit reversal, on Android and web.

### Missing or not proven

- End-to-end proof that every catalogue PDF workflow (create, download, manually delete, automatic keep-latest-10) works against a deployed-like filesystem/database.
- Full manual verification of receipt printing/sharing, camera permissions, WhatsApp handoff, chat media and notification deep links on the supported Android device.

## Phase 3 — offline reliability

### Working

- Android uses SQLCipher with a key held in Android secure storage. The code explicitly distinguishes Android encrypted storage from browser/other SQLite fallback.
- Local schema is versioned and has migration tests. Current local schema version is 17.
- Durable sync queue tracks account ownership, local sale references, retry/error state and one-time optimistic-stock rollback.
- Account switching is blocked while the previous account has outstanding queued work; account-specific cached snapshots are reset when a safe switch occurs.
- Server sync uses idempotent operation IDs and the client sync flow validates the authenticated identity before account-scoped synchronization.
- Permanent rejection rolls back optimistic stock once; manual retry reapplies the stock delta only when permitted.
- Sync runs on connectivity restoration and app foregrounding; pagination includes cursor-progress protection.
- Sync queue UI filters work by the active account.

**Evidence:** `mobile/lib/data/local_database.dart`, `mobile/lib/data/sync_repository.dart`, `mobile/lib/data/sync_policy.dart`, `mobile/lib/features/sync/sync_queue_page.dart`, `mobile/test/local_database_migration_test.dart`, `mobile/test/sync_reliability_test.dart`.

### Partial or needs correction

- Offline writes are not universal. Core sale creation, stock adjustments, sale-status changes and selected queue-backed fulfilment/shipping operations are supported; supplier payment/stock intake editing and customer payment verification remain online-only.
- Cold-start sign-in without a valid locally available session is not supported offline.
- Browser storage is not SQLCipher-encrypted; the UI/API must not describe it as encrypted at rest.
- App database key loss or local database corruption is fail-closed and preserves the file, but a tested user-facing recovery/re-provision path is not evidenced.
- Architecture migration is incremental: session, dashboard and sale creation use repository/controller/use-case boundaries, while many large screens still call API services directly. The architecture test proves boundaries exist, not that all screens have migrated.

### Missing or not proven

- Physical airplane-mode tests, process-kill/reopen tests, network interruption during each write type, retry-after-re-authentication, duplicate prevention on device, and account-switch attempts with pending/failed/auth-required queue entries.
- Device evidence for encrypted database persistence and Android Keystore recovery after app update/reinstall.

## Phase 4 — UI modernisation

### Working

- A central Material 3 `brandTheme` defines Oma green/orange roles, light/dark palettes, typography, cards, fields, navigation and controls.
- Branded loader is used in the account-scope protection state.
- Role identity badge component and profile/admin UI foundations exist.
- The app shell has a consistent seven-area workspace; responsive web layouts and browser tests exist.
- A design-system regression test verifies key theme tokens, Material 3, typography and input/touch-target defaults.

**Evidence:** `mobile/lib/core/brand_theme.dart`, `mobile/lib/brand_loader.dart`, `mobile/lib/widgets/user_identity_badge.dart`, `mobile/test/brand_theme_test.dart`, `mobile/lib/features/shell/app_shell.dart`.

### Partial or needs correction

- `docs/OMA_SALES_UI_AUDIT.md` still has every screen-level and design-quality acceptance checkbox unchecked. It explicitly says the inventory does not claim the app is finished.
- The existence of a shared theme does not prove every screen uses it consistently. Current pages still contain local styling, icon-only patterns and varied card/form treatments.
- The dashboard, sales, products, finance, fulfilment, chat, profile, reports, notifications, admin and sync screens have not all been evidenced with focused widget tests and reviewed screenshots at compact phone, large phone, tablet and desktop widths.
- The recent Playwright responsive test covers the web workspace at 360/390/412/768 widths, but it is not a replacement for Flutter Android screen-by-screen layout testing.
- Accessibility coverage is limited: a responsive browser test was extended to check a navigation hit area and focus visibility, but broad screen reader semantics, text scaling, contrast and keyboard traversal are not established.

### Missing or not proven

- Full screen redesign/acceptance, consistent illustrative iconography, loading/empty/error/offline/success state review, reduced-motion behavior, text scaling, contrast and semantics checks.
- Device screenshots and physical navigation evidence for the Samsung S22 Ultra Android 16.

## Phase 5 — testing and production readiness

### Working

- CI backend job compiles backend/migrations, runs the full pytest suite, verifies one Alembic head, application factory/health route, API 404/405 behavior and fail-closed production secret handling.
- CI mobile job runs Flutter analysis, Flutter tests, architecture tests, sync-reliability tests, builds an Android ARM64 debug APK, checks package/SDK/native-library contract and builds Flutter Web.
- A manual signed Android release workflow exists separately from the debug CI build.
- API permission, session, CSRF, security-header, API error, migration/runtime-schema, financial, stock, delivery, push, catalogue and report test suites are present.
- On audited commit `62a91bf`, backend CI passed **210 tests**; mobile CI passed **33 Flutter tests, 3 architecture tests and 5 sync-reliability tests**, built the Android ARM64 debug APK and Flutter Web, and passed the package contract (package `com.omagroup.salesapp`, min SDK 34, target SDK 36).

### Current CI failure

The latest CI run for audited commit `62a91bf193f84c9c71c8fd7275ea72b71669c317` is **failed overall**:
- Backend: passed.
- Mobile: passed.
- Web: failed at “Verify committed Flask export matches the tested Next.js build”.
- The failure reports one missing hashed CSS file, one extra old hashed CSS file and content mismatches in `404.html`, `404/index.html`, `index.html` and `index.txt`.
- The Next.js build itself and TypeScript strict check passed. Playwright and artifact upload were skipped after the parity failure.
- Root cause in workflow configuration: `.github/workflows/sync-next-web.yml` only auto-triggers on branch `milestone-3-platform`, not `main`; meanwhile the active CI and product branch are `main`. The web source changed on `main`, but the Flask-served static export was not synchronized. This is a release-blocking source/export drift.

**CI run:** https://github.com/guylikesweet/Oma-db/actions/runs/52683240485

### Partial or needs correction

- Flutter analysis completes successfully but reports **9 issues**. They did not fail the job; review and resolve or explicitly baseline them.
- Backend CI uses SQLite for its test database. It verifies the migration graph has one head but does not establish a full migration/restore rehearsal against the production database engine and sanitized production-like data.
- The debug APK is not the signed release APK. The manual release workflow has not been evidenced as run successfully in this audit.
- The release readiness document records that Render's production HTTP health-check path was blank at its last live audit, and that production database backup/restore policy was not verified. Those observations are dated 2026-12-21 and need a fresh owner-side check.
- The CI static export parity failure prevents a green all-jobs release signal even though backend/mobile pass.

### Missing or not proven

- Green all-jobs CI on the latest main commit after synchronizing the exact static export.
- Signed release APK artifact, checksum and signing evidence from the manual release workflow.
- Samsung S22 Ultra Android 16 acceptance and supported desktop/tablet real-device checks.
- Sanitized PostgreSQL backup/restore drill, migration rehearsal, and previous-app/current-schema rollback compatibility.
- Production health-check configuration, live API health verification, monitoring/latency baseline and operational rollback rehearsal.
- Staff support/recovery runbook sign-off.

## Prioritized correction register

| Priority | Finding | Required correction / acceptance evidence |
|---|---|---|
| **P0 — release blocker** | Next.js and Flask-served static export are out of sync; latest web CI fails parity. Auto-sync workflow watches obsolete `milestone-3-platform` rather than `main`. | Correct the workflow trigger/branch contract, regenerate and commit the exact export, then require all backend/mobile/web jobs and Playwright to pass on the same main SHA. |
| **P1 — financial/business rule** | Shared-space UI allows 0% while backend rejects it for eligible lines. | Make UI and API validation identical; add API and web regression tests for 0, 10, 40 and out-of-range values. |
| **P1 — financial/business rule** | Shared-space 20% approved usable-space threshold and smaller inserted-goods full-CBM rule are not represented/enforced in persisted data. | Add an auditable per-item approval snapshot and server-side eligibility/CBM rule; test boundary and mixed-item cases. |
| **P1 — financial/business rule** | Shared-space discount reason is not stored or shown in arrival/customer notice. | Persist handler reason alongside percentage; include reduced amount and reason in the relevant notification; add API/message tests. |
| **P1 — release acceptance** | No physical Android/offline acceptance evidence. | Record S22 Ultra Android 16 results for install/update, offline queue, account isolation, media, printing and notifications. |
| **P1 — data safety** | No verified PostgreSQL restore/migration rehearsal or rollback compatibility evidence. | Complete isolated sanitized restore and migration/rollback rehearsal; do not use production for test migrations. |
| **P2 — UI quality** | Screen-level UI audit is entirely unchecked; theme-only tests do not certify the whole app. | Complete screen inventory with reviewed screenshots, focused widget/accessibility tests and phone/tablet/web acceptance. |
| **P2 — architecture/maintainability** | Large legacy screens and `app/api.py` remain broad; architecture boundaries are incremental. | Continue feature-by-feature extraction without changing API/business contracts; expand architecture checks. |
| **P2 — static analysis** | Flutter analyze reports 9 issues. | Review each issue and clear warnings/info or document intentional exceptions. |
| **P2 — operational readiness** | Production health-check, metrics baseline and signed release process lack current evidence. | Recheck Render health path, verify live health, capture representative latency metrics, run signed release workflow and rehearse rollback. |

## Recommended order of remediation

1. Restore the main-branch Next.js → Flask static-export parity and make CI green on one exact commit.
2. Correct shared-space validation, add approved usable-space/inserted-item fields and persist/display discount reason.
3. Add combined financial/inventory reconciliation and PostgreSQL migration tests.
4. Complete remaining Flutter UI screens and accessibility/responsive widget tests.
5. Run the signed release workflow, then complete physical-device and isolated-database acceptance gates.
6. Only after all evidence is recorded should Phase 4 and Phase 5 be marked complete.

## Audit limitations

- Source code, tests, migrations, CI definitions and the documented previous Render audit were inspected.
- The live production database contents, external database provider settings, live secrets and live Render dashboard were not inspected during this audit.
- CI results are tied to the exact commit listed above. Later commits require a new run.
- Physical hardware and a production-like PostgreSQL restore cannot be certified from repository inspection alone.
