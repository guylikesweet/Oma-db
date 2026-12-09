# OmaSales Native Migration — Milestone 1

This project is an isolated native-mobile replacement prototype. It is intentionally separate from the production Flutter app.

## Architecture decision

- Android UI: Kotlin + Jetpack Compose.
- Shared mobile domain foundation: Kotlin Multiplatform.
- Future iOS UI: SwiftUI, consuming the shared Kotlin framework.
- Web: remains a separate React / Next.js workstream.
- Backend: existing Flask API and PostgreSQL database remain authoritative.
- Hosting: existing Render deployment remains unchanged.

The KMP shared module contains platform-neutral app metadata, navigation destinations and validation. UI is deliberately not shared: Android uses Compose and iOS will use SwiftUI.

## Safety and package identity

- Preview Android application ID: `com.omagroup.salesapp.preview`.
- Production Flutter application ID remains `com.omagroup.salesapp`.
- Minimum Android API: 34 (Android 14).
- The preview currently uses sample-only dashboard data.
- Login fields are visual only; this milestone does not send credentials to the production API.
- No database writes, payment actions, or live customer records are available in this prototype.

## Build

The manual GitHub Actions workflow at `.github/workflows/build-oma-native-apk.yml` installs Gradle and Android SDK tools, runs unit tests, assembles a debug APK, and uploads it as an artifact.

The workflow is intentionally `workflow_dispatch` only. It has no push or pull-request trigger.

For a local Android Studio build, open this directory as a Gradle project with JDK 17 or newer and Android SDK platform 36 installed.

## Current implemented preview scope

- Native splash / brand introduction.
- Sign-in visual prototype.
- Dashboard preview with clearly labelled sample data.
- Bottom navigation for Overview, Sales, Products and More.
- Oma green/orange visual foundation and Material 3 components.

## Milestone 1 implementation status

The current code is a visual Compose prototype only. The login fields are not connected to `/api/v1/auth/login`; the dashboard figures and activity are sample data; Sales, Products and More currently change the page title but do not yet provide the corresponding business workflows. Secure session storage, profile and staff administration, real product/inventory management, POS, reporting, and API-backed dashboard data remain to be implemented and tested.

Use `docs/MILESTONE_1_ANDROID_PARITY_CHECKLIST.md` as the required feature-by-feature acceptance list. Do not mark Milestone 1 complete until every applicable item is implemented, the manual APK workflow succeeds, and the app is verified on a real Android device. Payment, shipping/fulfilment, Annie/team chat, offline transaction sync and iPhone remain in Milestone 2; the React/Next.js web replacement remains in Milestone 3.

The Flutter application remains the production client until the native replacement has passed feature parity, financial integrity, security and device testing.
