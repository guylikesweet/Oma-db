# Mobile + Flutter Web production deployment

This repository contains the Flask backend/database plus the Flutter Web and Android client.

- Render deploys the Flask backend from the repository root using render.yaml / run.py.
- The root route redirects to the same-origin staff workspace at /webapp/.
- The retired Flask/Jinja staff interface is not registered; the old /classic bookmark permanently redirects to /webapp/.
- The `/webapp/` route selects the React/Next.js static export when `OMA_NEXT_WEB_ENABLED=true`; otherwise it serves the proven Flutter Web build. Production must remain on Flutter until Next.js feature parity and staging acceptance are signed off.
- The Next.js client uses the Flask `/api/v1/*` API and the same database, with an encrypted browser offline-sale queue, browser push, CSV export and the canonical OmaBuy cart logo. Android retains its local SQLite/idempotent sync workflow and uses the same logo.
- Dashboard/profile identity is consistent across Flutter and Next.js: capitalized username, admin badge above the name, staff badge below. FCM token rotation and logout unregistration are wired into both clients; stable notification IDs/tags prevent duplicate tray alerts.
- The `sync-next-web.yml` workflow builds and copies the Next.js export to `app/static/next-web/`; CI compares that committed export with the build output to prevent stale bundles.
- Database migrations for mobile sync, session security, chat, profile data and landed-cost pricing are part of the production migration chain.

## Before releasing an APK

1. Run the manual .github/workflows/build-oma-apk.yml workflow.
2. Confirm the backend/mobile compatibility preflight passes.
3. Confirm flutter analyze passes.
4. Confirm the APK/AAB build completes.
5. Keep the Android signing configuration stable so updates preserve the installed app's local data.

## Before promoting the Next.js workspace

1. Require the latest backend, Flutter, Next.js typecheck/build and Playwright checks to pass.
2. Confirm the committed `app/static/next-web/` exactly matches the tested `web-next/out/` export.
3. Deploy to the isolated staging service with `OMA_NEXT_WEB_ENABLED=true` and verify the browser, API, push and offline-sale flows.
4. Keep production's flag unset until staging acceptance, backup/restore and rollback checks pass.
5. Promote only with an explicit release decision; Flutter remains the fallback by setting the flag false/unset.

## Before promoting Flutter Web

Run the manual `.github/workflows/build-oma-web.yml` workflow and verify the compiled Web application against the deployed `/api/v1/*` backend. The workflow publishes the compiled build to `app/static/webapp/`; the next Render deployment serves it from `/webapp/` when the Next.js flag is disabled.

Do not deploy an intermediate milestone without checking both the backend migration result and the generated client build.
