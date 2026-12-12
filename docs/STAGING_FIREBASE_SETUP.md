# Staging Firebase setup

These values are for the isolated Oma migration staging environment only. Do not put Firebase private keys in the repository, source code, build artifacts, or chat messages.

## iPhone Firebase client configuration

The native iOS preview bundle identifier is:

`com.omagroup.salesapp.iospreview`

In Firebase Console, add an iOS app to the same Firebase project used by the Oma Android and web clients, using that exact bundle identifier. Download its `GoogleService-Info.plist`.

Add one GitHub Actions repository secret:

- Preferred for mobile editing: `IOS_GOOGLE_SERVICE_INFO_PLIST` — paste the complete raw XML contents of the downloaded plist.
- Alternative: `IOS_GOOGLE_SERVICE_INFO_BASE64` — the base64-encoded contents of the plist.

The iOS validation workflow accepts either secret, validates the plist, and rejects a bundle identifier that does not match the preview app.

## Android Firebase client configuration

The native Android validation workflow now requires these GitHub Actions secrets and checks that they are non-empty before compiling:

- `FCM_API_KEY`
- `FCM_APP_ID`
- `FCM_MESSAGING_SENDER_ID`
- `FCM_PROJECT_ID`

The latest Android Firebase configuration validation passed.

## Firebase server credentials for staging delivery

The staging Render service needs a Firebase Admin service-account JSON from the same Firebase project as the mobile clients.

1. In Firebase Console, open Project settings → Service accounts and generate a new private key for the correct project.
2. In Render, open the isolated staging web service `oma-db-m2-staging-2kjz` → Environment.
3. Add `FIREBASE_CREDENTIALS_JSON` and paste the complete service-account JSON as its value.
4. Save and deploy the staging service. Do not add this key to production as part of this migration task.

After deployment, the staging smoke test calls notification diagnostics. It should report `firebase_admin_configured=true`. If it reports false, the server cannot deliver FCM messages; notifications remain safely queued in the outbox.

## Staging-only administrator access

The migration branch has a one-time reset guard that only operates when `OMA_PUBLIC_BASE_URL` exactly matches the isolated staging host. It is not enabled for production. The reset flag must be returned to false after the staging deployment completes.
