# Milestone 3 — platform readiness audit

Audit baseline: `main` at `3a25e014ab70b480e21acd9f4b9935fcabd3669b` (2026-12-20).

## Current architecture

- Flask is the backend and JSON API.
- The current staff browser client is the compiled Flutter Web application under `/webapp/`; `/` redirects there.
- `/classic` is a permanent redirect to Flutter Web. The former Flask/Jinja staff interface is not registered.
- There is no React/Next.js application in the audited `main` tree. A Next.js replacement/parallel desktop client remains a distinct, uncompleted deliverable; the Flutter client must remain available until feature parity and acceptance are demonstrated.

## Implemented on `milestone-3-platform` / PR #49

- `GET /api/v1/users` now has server-side admin authorization. UI hiding is not relied upon as the security boundary.
- Audit API supports actor, action, target, outcome, free-text and inclusive date filtering, plus bounded pagination.
- Flutter audit viewer exposes search and date filters.
- Audit events are protected against normal ORM edits/deletes. Clearing only the actor foreign key is allowed when a user is removed; the captured username and event details remain.
- Sales report API now returns admin-only COGS, gross profit, gross margin and net profit using the shared server-side calculation. Staff responses do not receive these financial totals.
- A read-only staging schema smoke-check script and tests are present. It compares the physical database against ORM tables/columns and the Alembic heads.

## Automated validation

- The first PR CI run reached the backend suite: 82 passed, one new pagination test failed because a negative offset was clamped. The implementation was corrected to reject out-of-range pagination.
- Further changes added report, staging-schema and audit-immutability tests.
- The latest full CI attempt has not completed; GitHub Actions has an older mobile job still marked in progress with no job steps/logs, while later attempts are queued/cancelled. Do not mark CI green until a run for the latest PR head completes.
- The previous main-source CI run at `a5110c67d354994fbef04b72c51ee9d3d57129ee` passed its backend and mobile jobs, but that does not validate the new Milestone 3 changes.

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

- [ ] Latest Milestone 3 PR backend and mobile CI complete successfully.
- [ ] Build and inspect the new React/Next.js desktop/tablet client; establish feature parity before switching the browser entrypoint.
- [ ] Correct production Render HTTP health-check configuration to `/healthz`.
- [ ] Repoint or replace staging without touching `native-android-migration` or PR #47; verify the staging database is isolated; deploy the PR and run the schema smoke gate.
- [ ] Run staging workflows for user roles, audit immutability, financial reports, profit allocations, sales/payments, batches, delivery, notifications and sync.
- [ ] Verify the external production database's automated backups, retention and point-in-time recovery; perform a restore drill into an isolated database.
- [ ] Verify production performance with usable metrics, then deploy only after staging sign-off.
- [ ] Record rollback steps and verify the previous application version remains compatible with the post-migration schema.
- [ ] Keep Flutter Web and Android operational. Retire Flutter only after replacement parity, production monitoring and explicit owner approval.

**Status:** implementation is underway; Milestone 3 is not complete or production-approved until every remaining gate above is evidenced.
