# OmaSales native iPhone preview

This is the first SwiftUI iPhone client for the isolated native migration. It talks to the existing Flask API and uses the shared Kotlin Multiplatform framework for cross-platform rules. It does not replace the Flutter production app.

## Build
Install Xcode and XcodeGen, then run xcodegen generate --spec native-ios/project.yml --project native-ios. Then run xcodebuild test -project native-ios/OmaSales.xcodeproj -scheme OmaSales -destination 'platform=iOS Simulator,name=iPhone 16 Pro' CODE_SIGNING_ALLOWED=NO.

The Xcode build phase compiles OmaSalesShared from native-android/shared for the iOS Simulator.

## Configuration and acceptance
- Default API is the production Oma API in read-only mode.
- For write testing, supply OMA_API_BASE_URL pointing to a staging API; keep production writes disabled.
- Push code is integrated through Firebase Messaging. Create an iOS Firebase app with bundle ID `com.omagroup.salesapp.iospreview`, add its `GoogleService-Info.plist` to `native-ios/Resources/`, and configure an APNs authentication key in Firebase. For CI, store the base64-encoded plist as the `IOS_GOOGLE_SERVICE_INFO_BASE64` GitHub secret. No user-specific Firebase credentials are committed.
- Enable the Push Notifications capability for the iOS App ID in the Apple Developer portal and include the matching provisioning entitlement when preparing a signed device build.
- App Store/TestFlight distribution requires the owner's Apple Developer signing team and provisioning profile. Simulator CI does not need signing.
- Final physical iPhone verification remains a release acceptance step.