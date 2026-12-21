# Milestone 3 — Intelligent Operations, Performance & Production Readiness

Audit date: 2026-12-21

## Scope and branch contract

- `main` is the supported OmaSales Flutter Web/Android application and Flask API.
- `native-android-migration` remains the separate future migration branch and is not modified by this milestone.
- No third milestone branch is used. Older references in this document to `milestone-3-platform` are obsolete.
- iOS is outside this milestone.

## Implemented on `main`

### Intelligent operations

- Annie remains a read-only, database-backed Oma assistant. Business answers are derived from Oma records and process guidance; this work does not add paid external LLM calls or web search.
- The scheduled Annie workflow is active and uses GitHub OIDC to authenticate its scheduled-reminder request. The workflow has a five-minute cadence, bounded execution time, retry handling and concurrency protection.
- Annie's sales-period summaries use SQL aggregates rather than loading seven complete sales collections.
- Customer/order lookups filter in SQL across the complete active ledger, calculate the complete matching outstanding balance in SQL, and return at most the 20 most recent order details. Generic wording such as "money" is excluded from customer-name matching.
- Recent sales use batched relationship loading. Shipment-batch and delivery summaries use grouped SQL counts/quantities instead of loading all linked sales and sale items.
- Regression coverage verifies payment voiding, full-ledger customer totals, bounded detail results, and batch/delivery counts.
- Notification delivery continues through the durable outbox with retry/expiry handling and stable event identifiers. Offline sync continues to preserve operations blocked on re-authentication.

### Performance and observability

- Flask responses expose a `Server-Timing` duration alongside the existing `X-Request-ID`.
- Slow requests (at least one second) and server-error responses emit a structured warning containing method, path, status, duration and request ID; request bodies, credentials and query strings are not logged.
- Dashboard journey totals are streamed in batches rather than retaining the entire sales ledger in memory.
- Annie's high-volume summaries and lookups use bounded result materialization and aggregate queries.

### Android release pipeline

- The release APK workflow is manual-only, restricted to `main`, and builds a signed release APK.
- It verifies the Android package name, min SDK 34, target SDK 36, ARM64 native library and APK signature before publishing the artifact.
- The regular CI debug APK is a validation artifact only; it is not the release distribution workflow.

## Automated verification

The latest full CI run before this readiness-record refresh passed all three jobs:

- Backend test suite, migration graph, application factory/health route, API error handling and production secret-key checks.
- Flutter analyze, Flutter tests, architecture tests, sync-reliability tests, Android 14+ ARM64 APK compilation/package contract and Flutter Web release build.
- Web strict type checking, static export consistency and browser regression tests.

The request-timing, batch/delivery aggregation and manual-release workflow contract changes are being verified by the CI run triggered by this commit.

## Live Render audit

### Production service

- Service: `Oma-db` (`https://oma-db.onrender.com`), connected to `main`, automatic deploys enabled.
- The latest Annie query optimisation was deployed successfully from `main`.
- The live service is on the Free plan with one instance in Oregon.
- The production environment contains the expected names for `DATABASE_URL`, `SECRET_KEY` and Firebase configuration; secret values were not read.
- The application implements `/healthz`, and the repository Blueprint specifies `/healthz`, but the live Render service's HTTP health-check path is currently blank. Render is therefore not using that endpoint for deploy readiness.
- Recent Render request-log queries returned no 5xx request entries. The error-level log query returned one historical build error from 2026-12-20 (a failed build attempt that could not find `requirements.txt`); subsequent deploys succeeded.
- CPU and memory time series were available, but HTTP request-count and latency series were empty. There is not enough live traffic telemetry to certify p95 latency or production capacity.

### Database and staging

- The production service has a configured `DATABASE_URL`, but no production database appears as a Render-managed Postgres resource in this workspace. The production database provider's backup retention, point-in-time recovery and restore process have not been verified.
- The only Render Postgres instance visible is the separate staging database. It is on the Free plan, has no high-availability configuration and is scheduled to expire on 2027-01-10. It is not production backup storage.
- The existing `oma-db-m2-staging-2kjz` service and its paused Blueprint remain connected to `native-android-migration`. They were intentionally left untouched; they are not a valid staging environment for validating changes on `main`.

## Remaining owner-side acceptance gates

These are environment/device checks, not code tasks that can be truthfully marked complete from repository CI alone:

- [ ] In Render Dashboard, set the production service's HTTP health-check path to `/healthz` and verify a deploy reaches `live` with the check enabled.
- [ ] Trigger the manual signed release APK workflow from `main`; confirm the GitHub signing/Firebase secrets are present and retain the artifact checksum and signing result.
- [ ] On a physical Android device, verify encrypted database migration/recovery across app restarts, offline queue recovery after connectivity and re-authentication, FCM token rotation/deduplication, and scheduled/Annie notification delivery.
- [ ] Verify the external production database's backup policy and retention with its provider, then complete a restore drill into an isolated database.
- [ ] Run a representative-data performance test and collect non-empty HTTP latency/request metrics before setting production capacity targets.
- [ ] If staging acceptance is required, provision or approve a separate `main`-based staging environment with an isolated database. Do not repoint or modify `native-android-migration`.
- [ ] Record and rehearse the rollback path, including compatibility of the previous application version with the current database schema.

**Status:** Milestone 3 code implementation is on `main` and CI-verified. Production readiness is not fully signed off until the owner-side health-check, release-artifact, physical-device, database-restore and performance gates above are evidenced.
