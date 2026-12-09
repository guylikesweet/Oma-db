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

## Current preview scope

- Native splash / brand introduction.
- Sign-in visual prototype.
- Dashboard preview with clearly labelled sample data.
- Bottom navigation for Overview, Sales, Products and More.
- Oma green/orange visual foundation and Material 3 components.

## Not yet implemented

- Live API authentication and token storage.
- Real dashboard data.
- Sales, products, payments, inventory and fulfilment screens.
- Offline database, operation queue and conflict resolution.
- Push notifications and Annie integration.
- SwiftUI iOS application shell.

These are subsequent migration milestones. The Flutter application remains the production client until the native replacement has passed parity, financial integrity, security and device testing.
