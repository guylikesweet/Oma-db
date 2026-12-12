# OmaSales Native Mobile Migration — Repository Audit

**Audit baseline:** `main` at the time `native-android-migration` was created.  
**Implementation branch:** `native-android-migration`.

## Existing system found

### Mobile
- Existing client is Flutter under `mobile/`.
- Package/application ID: `com.omagroup.salesapp`.
- Flutter SDK constraint in `mobile/pubspec.yaml`: Flutter 3.47.9 or newer, Dart 3.5+.
- Existing mobile dependencies include Riverpod, HTTP, SQLite/sqflite, secure storage, biometric authentication, Firebase Messaging, local notifications, connectivity monitoring, WorkManager, image/audio handling, PDF/printing and local model integration.
- Existing app code is large and established; it must remain intact during migration.

### Backend and data
- Flask backend is under `app/`; API blueprint is in `app/api.py`.
- New mobile development is expected to use versioned `/api/v1/*` routes.
- API authentication uses bearer tokens. Login is `POST /api/v1/auth/login`; response includes a token, user/role details and a biometric credential.
- PostgreSQL is the authoritative database. Keep sales, payments, inventory, shipping, deliveries, staff permissions, audit history and Annie data on the server.
- Existing API supports idempotent mobile writes and offline/sync-oriented operations. Native clients must preserve those contracts.

### Existing automation
- Existing Flutter workflow: `.github/workflows/build-oma-apk.yml`.
- Existing CI and web workflows remain in place.
- The new native workflow is separate and manual-only; it must not replace or modify the Flutter production workflow.

## Migration architecture

1. Kotlin Multiplatform holds platform-neutral mobile domain models, validation, API contracts and sync rules.
2. Android UI is native Jetpack Compose.
3. The current migration scope is Android only; no iOS target or iOS build is part of this project.
4. Web is a separate Next.js client under `web-next/` and is validated independently.
5. Flask + PostgreSQL remain the single backend and source of truth.

## Migration safety requirements

- Keep `main` as production.
- Do not rename or replace the existing Flutter package ID.
- Keep the native preview package ID separate: `com.omagroup.salesapp.preview`.
- Do not point experimental write operations at production until a staging API/database is available.
- Do not migrate money calculations into UI code; use the existing server rules and tested shared domain logic.
- Require parity tests for sale creation, payment recording, receipts, Pay Small Small, stock, shipping calculations, batch locks, arrival-month rates, discounts and delivery completion.
- Retain the Flutter client until the native Android replacement passes all milestone gates and user acceptance.

## Current milestone outcome

The native Android implementation is in `native-android/`. It contains a Kotlin Multiplatform shared validation module and a Jetpack Compose app using the existing authenticated `/api/v1/*` backend. Production writes are blocked by default for the production API URL. The native package remains `com.omagroup.salesapp.preview` so it can coexist with the existing Flutter package during migration.
