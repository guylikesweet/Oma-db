# Milestone 3 — platform readiness audit

Audit baseline: `main` at `3a25e014ab70b480e21acd9f4b9935fcabd3669b` (2026-12-20).

## Current architecture

- Flask is the backend and JSON API.
- The current staff browser client is the compiled Flutter Web application under `/webapp/`; `/` redirects there.
- `/classic` is a permanent redirect to Flutter Web. The former Flask/Jinja staff interface is not registered.
- The audited `main` tree remains Flutter Web. The `milestone-3-platform` branch now contains the React/Next.js workspace and its Flask-served static export. `OMA_NEXT_WEB_ENABLED=true` selects Next.js at `/webapp/`; unset/false keeps Flutter Web. Production remains on Flutter because the production service does not currently define this flag.

## Implemented on `milestone-3-platform` / PR #49

- `GET /api/v1/users` now has server-side admin authorization. UI hiding is not relied upon as the security boundary.
- Audit API supports actor, action, target, outcome, free-text and inclusive date filtering, plus bounded pagination.
- Flutter audit viewer exposes search and date filters.
- Audit events are protected against normal ORM edits/deletes. Clearing only the actor foreign key is allowed when a user is removed; the captured username and event details remain.
- Sales report API now returns admin-only COGS, gross profit, gross margin and net profit using the shared server-side calculation. Staff responses do not receive these financial totals.
- A read-only staging schema smoke-check script and tests are present. It compares physical tables/columns against ORM metadata and applied Alembic revisions against repository heads.
- The Next.js workspace has role-aware navigation, an encrypted offline-sale queue, browser push, CSV export, and operational pages for sales, products, payments, shipping, batches, deliveries, reports, chat, notifications, Annie, settings, staff and audit.
- The Next.js UI now includes the 50/30/20 profit-allocation ledger with independent per-bucket transfer recording; admin-only COGS/profit/margin report totals; and the shared-space discount 0-or-10–40% validation.
- Dashboard and profile now use the same identity component: usernames display with an initial capital; admin/primary-admin badges sit above the name and staff badges below it.
- A dedicated workflow now rebuilds and synchronizes the Next.js static export into `app/static/next-web`. The CI job compares the generated build against the committed Flask-served export to prevent stale assets.

## Automated validation

- The first PR CI run reached the backend suite: 82 passed, one new pagination test failed because a negative offset was clamped. The implementation was corrected to reject out-of-range pagination.
- Further changes added report, staging-schema and audit-immutability tests.
- CI run `50620828434` at head `5a9bce44` passed: 103 backend tests; Flutter analyze/unit/architecture/sync tests; Android 14+ ARM64 debug compile and package/platform contract; Flutter Web release build; Next.js strict typecheck/static build and 30 Playwright tests.
- Subsequent changes added profit-allocation UI and tests, role identity consistency, extra regression suites from the previously validated implementation, static-export synchronization and a stale-export diff gate. They still require a fresh complete CI run on the latest PR head.

## Render environment audit

### Production

- Service: `Oma-db`, branch `main`, auto-deploy enabled.
- Latest production deploy at the audit baseline is marked `live`.
- The recent error-level log query returned no entries.
- The service exposes `/healthz`, but its current Render service configuration has an empty HTTP health-check path even though the repository Blueprint specifies `/healthz`. This configuration drift still needs to be corrected in Render.
- Render metrics returned empty time series, so this audit cannot certify latency, CPU or memory performance.
- The production database is not a Render Postgres resource in this workspace. Its provider backup/restore policy and a restore drill have not been verified.

### Staging

- Existing service: `oma-db-m2-staging-2kjz`.
- It is connected to `native-android-migration`, not `main` or `milestone-3-platform`; that branch and PR #47 are intentionally left untouched.
- Its latest three deploys failed. The deploy logs identify the cause: its start command calls `scripts/staging_schema_smoke.py`, which was missing from the configured branch. The script now exists on `milestone-3-platform`.
- The Render service-management tools available in this session do not expose a branch-change operation. Before staging verification, the service must be safely pointed at `milestone-3-platform` (or a new approved staging service must be configured) and the latest deploy must reach `live`.
- The staging Postgres database is a separate Render free-tier database, currently available but scheduled to expire on 2027-01-10. It has no high-availability configuration. Do not treat it as durable backup storage.

## Remaining acceptance gates — not signed off

- [ ] Latest Milestone 3 PR backend, Flutter, Android compile, Flutter Web and Next.js/Playwright CI complete successfully, including the static-export equality check.
- [ ] Complete the new profit-allocation, username/badge and report-privacy Playwright tests; confirm desktop/tablet/phone and keyboard/screen-reader acceptance.
- [ ] Correct production Render HTTP health-check configuration to `/healthz`.
- [ ] Repoint or replace staging without touching `native-android-migration` or PR #47; verify the staging database is isolated; deploy the PR and run the schema smoke gate.
- [ ] Run staging workflows for user roles, audit immutability, financial reports, profit allocations, sales/payments, batches, delivery, notifications and sync.
- [ ] Verify the external production database's automated backups, retention and point-in-time recovery; perform a restore drill into an isolated database.
- [ ] Verify production performance with usable metrics, then deploy only after staging sign-off.
- [ ] Record rollback steps and verify the previous application version remains compatible with the post-migration schema.
- [ ] Keep Flutter Web and Android operational. Retire Flutter only after replacement parity, production monitoring and explicit owner approval.

**Status:** implementation is underway; Milestone 3 is not complete or production-approved until every remaining gate above is evidenced.
