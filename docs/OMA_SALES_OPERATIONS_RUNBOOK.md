# OmaSales operations and recovery runbook

This document describes the recovery controls currently present in the OmaSales application. It is not a substitute for checking the live Render and Firebase account state.

## 1. First checks during an incident

1. Open the Render service dashboard and check the latest deploy, service events, and logs.
2. Check the public database health probe at `/healthz`. A healthy response reports both the service and database as `ok`.
3. For an authenticated administrator, open **More → System diagnostics** in OmaSales. Review API/database status, active users, enabled push devices, chat activity, notification queue states, and Annie reply task failures.
4. Open **More → Push delivery health** to inspect the signed-in account's registered devices, channel versions, pending/failed outbox rows, and recent delivery errors.
5. When reporting an API failure, include the response's `X-Request-ID` header. Do not include passwords, bearer tokens, FCM tokens, or customer payment details in support messages.

## 2. Push notification recovery

The server stores notification events in the durable `notification_outbox` table before attempting FCM delivery.

- `pending`: waiting for a delivery attempt.
- `sending`: claimed by a worker while FCM calls are in progress.
- `sent`: accepted by at least one enabled device.
- `failed`: exhausted the configured delivery attempts.
- `expired`: remained pending beyond the seven-day delivery window.

A worker claim is released if it remains in `sending` for more than ten minutes. This allows a later flush to recover after a worker restart. A push accepted by FCM immediately before a process crash can still be retried after lease expiry; stable notification IDs and platform collapse/tag identifiers reduce duplicate presentation.

If push delivery is degraded:

1. Check Firebase configuration in the Render environment without copying secret values into chat or logs.
2. Check whether the affected user's device is enabled and has a recent `last_seen_at` value.
3. Check the recent error text in **Push delivery health**.
4. Confirm notification permission is enabled on the device and that OmaSales is not blocked by the operating system.
5. Reopen OmaSales while authenticated so token registration can retry. Use **Test push notifications** only after confirming the device is registered.

## 3. Team chat and Annie

- Team chat stores messages and supported attachments in the database; the app polls while the chat is active and pauses its polling while backgrounded.
- The chat screen retains failed optimistic messages and exposes **Try Again** rather than silently discarding them.
- Read receipts advance only while the user is at the visible end of the conversation.
- Private Annie messages are restricted by the backend to the primary administrator. The mobile screen also checks that role before loading or sending.
- Annie's Android model download stores resumable partial bytes in the app support directory. Use **More → More features → Download Resources** to resume. Pausing preserves the partial file; cancel currently means pause/resume rather than deleting the downloaded bytes.
- Annie's on-device model uses the supplied, permission-filtered Oma snapshot. The business assistant is read-only and does not use an external paid AI provider or web search.

Tagged server-side `@Annie` questions are committed to the durable reply queue with the original chat message. A short-lived app-context worker normally processes them immediately; the trusted GitHub Actions scheduler also checks the queue every five minutes and recovers claims left by a worker restart. Failed tasks remain visible in diagnostics.

If Annie is not responding, first check **More → System diagnostics** for pending, processing, or failed reply tasks and the Render logs for the request ID. Confirm the original tagged message still exists and the asking account is active. An administrator can retry an individual failed task from that diagnostics screen after reviewing its error; retries reset the attempt counter and remain idempotent against the original message.

## 4. Offline sync recovery

1. Open **More → Sync queue**.
2. Review pending, failed, and retrying operations.
3. Restore a stable network connection and authenticate again if the session expired.
4. Retry failed operations from the queue. Do not create a second sale manually while an earlier sale operation is still pending; server idempotency is intended to prevent duplicate writes.
5. If the queue remains stuck, capture the operation type, timestamp, and request ID where available. Do not share customer secrets or authentication tokens.

Do not clear local app data as a first-line fix: unsynced operations may exist only on the device.

### Cold-start offline session restoration

After a successful online sign-in and account-scope verification, OmaSales stores the staff identity in the encrypted local database alongside the saved bearer token. On a later cold start without network access, the app can restore that previously verified identity and open the local workspace. First-time sign-in still requires connectivity. A server-confirmed HTTP 401 clears both the saved token and cached identity; temporary network failures do not erase them. Signing out or the inactivity lock also clears the cached identity while preserving queued operations for the original account.

### Local encrypted-cache recovery

If Android reports that the encrypted local database exists but its Android Keystore key is unavailable, OmaSales offers **Recover from server** and **Sign in to recover** on the startup error screen. The first uses the saved session; the second allows the staff member to authenticate again if the saved token has expired. Both require a working network and a server-verified staff identity. The recovery action moves the unreadable encrypted database and its WAL/journal sidecars into a timestamped recovery archive, provisions a new SQLCipher key, and rebuilds the local workspace from the authenticated server snapshot.

- If server identity verification fails, no local database files are changed.
- The old encrypted file is archived, not deleted. Do not remove it manually; it may be useful for later forensic recovery if the original key becomes available.
- Offline actions that existed only inside a database whose encryption key is irretrievably lost cannot be recovered from that database. The recovery screen explains this before the owner confirms.
- If pending queue rows have no provable staff-account owner, sync fails closed. The app will not assign them to whichever staff member signs in first. Sign in with the original account or contact the administrator; do not clear app data.

## 5. Database backups and restoration

Render PostgreSQL backup availability, retention, and restore points depend on the database plan and the live Render account configuration. Verify those settings in the Render dashboard rather than assuming a particular schedule.

Before a restore:

1. Identify the incident time and the last known-good database restore point.
2. Record the current database identity and the restore point selected.
3. Confirm the business owner has approved the restore and understands that writes after the restore point may be lost.
4. Follow Render's current restore procedure and verify database connectivity, Alembic migrations, authentication, sales, payments, shipping batches, audit history, and sync operations before resuming normal use.

Never run destructive SQL, reset production data, or restore an older database over the live database without explicit owner approval.

## 6. Deployment and migration safety

- The existing Render deploy process applies Alembic migrations. Review migration ancestry and generated SQL before a production deployment.
- Do not manually edit the live database schema to bypass a failed migration.
- If a migration fails, preserve the complete Render log and request ID, inspect the migration revision chain, and prepare a forward fix or a reviewed downgrade plan.
- Do not trigger an APK release or production deploy as part of a diagnostics exercise.

## 7. Data protection note

On Android, the native local business database now uses SQLCipher. A random database key is stored through `flutter_secure_storage`, which protects the key with Android Keystore. First launch after this upgrade exports the existing plaintext SQLite database to an encrypted file, checks SQLCipher integrity and key table row counts, promotes the encrypted file, and only then removes the old plaintext file. Android backup is disabled so encrypted database files are not restored without their device-bound key.

The browser/desktop fallback does not currently use SQLCipher. The Android encryption path still requires final device and restart verification before it is treated as production-verified. Do not infer encryption from Android device lock or application login alone.
