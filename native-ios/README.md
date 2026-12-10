# OmaSales native iPhone preview

This is the first SwiftUI iPhone client for the isolated native migration. It talks to the existing Flask API and uses the shared Kotlin Multiplatform framework for cross-platform rules. It does not replace the Flutter production app.

## Build
Install Xcode and XcodeGen, then run xcodegen generate --spec native-ios/project.yml --project native-ios. Then run xcodebuild test -project native-ios/OmaSales.xcodeproj -scheme OmaSales -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO.

The Xcode build phase compiles OmaSalesShared from native-android/shared for the iOS Simulator.

## Configuration and acceptance
- Default API is the production Oma API in read-only mode.
- For write testing, supply OMA_API_BASE_URL pointing to a staging API; keep production writes disabled.
- Push registration on iOS still requires an iOS Firebase app configuration and APNs authentication key. No iOS app credentials are currently committed.
- App Store/TestFlight distribution requires the owner's Apple Developer signing team and provisioning profile. Simulator CI does not need signing.
- Final physical iPhone verification remains a release acceptance step.