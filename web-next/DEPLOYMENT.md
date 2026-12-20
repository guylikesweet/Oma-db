# Next.js workspace deployment

- The Next.js app is built as a static export with base path `/webapp`.
- Flask serves the export from `app/static/next-web/` through the same-origin `/webapp/` route.
- `OMA_NEXT_WEB_ENABLED=true` selects Next.js. Unset/false keeps the existing Flutter Web app as the fallback.
- The browser client calls the existing `/api/v1` endpoints; do not point it at a separate API host.
- `.github/workflows/sync-next-web.yml` rebuilds the app and synchronizes the exact export into Flask's static directory.
- The main CI workflow compares every generated file hash against the committed Flask export. A mismatch blocks the PR.
- Never enable the feature flag in production until staging feature parity, offline-sale synchronization, push, accessibility, financial reconciliation, backup/restore and rollback acceptance are complete.
