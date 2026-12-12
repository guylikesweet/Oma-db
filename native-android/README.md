# OmaSales Native Android

This branch contains the Android-only native OmaSales application.

## Architecture

- Android UI: Kotlin + Jetpack Compose / Material 3.
- Shared business validation: Kotlin Multiplatform common code, compiled for Android only.
- Backend and source of truth: existing Flask API and PostgreSQL on Render.
- Android namespace/application ID: `com.omagroup.salesapp.preview` (kept separate from the existing Flutter app ID `com.omagroup.salesapp` during migration).
- Minimum Android version: API 34 (Android 14).
- No emulator is created or run. Automatic CI executes shared and Android JVM tests and compiles Compose/API instrumentation test sources without packaging an app or instrumentation APK.

## Implemented functionality

- Staff sign-in through the existing authenticated API, encrypted session storage, sign-out and password change.
- Live dashboard KPIs, sales trends, journey-stage counts and recent sales.
- Product catalogue, search/filter, product create/edit/delete, stock adjustment/history, product photos, admin-only costing and landed-cost calculation.
- POS cart and server-backed sale creation, order details, search/pagination, timeline and permitted status updates.
- Sales, inventory and shipping reports with CSV export and native print support.
- Company settings, staff profile, avatar, staff administration, audit log and persisted appearance preference.
- Adaptive phone/tablet navigation, offline pending-sale queue and sync, push-notification integration, Annie/team chat and shipping/delivery/payment screens.

## Validation policy

- Automated shared and Android unit tests are required.
- Compose/API instrumentation test sources are compiled in CI, but neither app nor test APKs are packaged and no device test is launched.
- Manual Android APK workflow runs unit tests, compiles instrumentation tests, assembles the debug APK, verifies it exists and uploads it as an artifact.
- No staging workflow or production deployment is part of this migration.

## APK build

Open GitHub Actions → **Build OmaSales Native Android APK**, select `native-android-migration`, and run the workflow manually. The uploaded artifact is `omasales-native-android-debug`.

Do not merge this branch into `main` or deploy production as part of this work.
