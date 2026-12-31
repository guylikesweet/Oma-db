import 'package:flutter_test/flutter_test.dart';

import '../lib/data/api_client.dart';
import '../lib/data/sync_policy.dart';

void main() {
  group('SyncPolicy', () {
    test('never replaces a snapshot while any unsynced queue state exists', () {
      expect(SyncPolicy.canReplaceServerSnapshot(const []), isTrue);
      for (final status in SyncPolicy.bootstrapBlockingStatuses) {
        expect(SyncPolicy.canReplaceServerSnapshot([status]), isFalse,
            reason: '$status operations must be preserved during bootstrap');
      }
      expect(SyncPolicy.canReplaceServerSnapshot(['synced']), isTrue);
    });

    test('does not adopt pending queue rows with missing or foreign ownership', () {
      expect(SyncPolicy.canAdoptUnownedQueue(
        hasUnownedPending: false, hasForeignPending: false,
      ), isTrue);
      expect(SyncPolicy.canAdoptUnownedQueue(
        hasUnownedPending: true, hasForeignPending: false,
      ), isFalse);
      expect(SyncPolicy.canAdoptUnownedQueue(
        hasUnownedPending: false, hasForeignPending: true,
      ), isFalse);
    });
    test('adopts legacy ownerless rows only for the previously verified account', () {
      expect(SyncPolicy.isPreviouslyVerifiedAccount(
        storedAccountId: 42, targetAccountId: 42,
      ), isTrue);
      expect(SyncPolicy.isPreviouslyVerifiedAccount(
        storedAccountId: 41, targetAccountId: 42,
      ), isFalse);
      expect(SyncPolicy.isPreviouslyVerifiedAccount(
        storedAccountId: null, targetAccountId: 42,
      ), isFalse);
    });
    test('allows a scope switch only when every unresolved operation belongs to the verified account', () {
      // No unresolved rows, or rows already stamped with the target account,
      // are safe to retain while replacing the old server-owned cache.
      expect(SyncPolicy.canAdoptUnownedQueue(
        hasUnownedPending: false,
        hasForeignPending: false,
      ), isTrue);
      // Missing ownership and another staff account's queue must never be
      // silently reassigned during sign-in.
      expect(SyncPolicy.canAdoptUnownedQueue(
        hasUnownedPending: true,
        hasForeignPending: false,
      ), isFalse);
      expect(SyncPolicy.canAdoptUnownedQueue(
        hasUnownedPending: false,
        hasForeignPending: true,
      ), isFalse);
    });

    test('classifies client errors as permanent', () {
      expect(SyncPolicy.isPermanentError(ApiException(400, 'bad request')), isTrue);
      expect(SyncPolicy.isPermanentError(ApiException(401, 'unauthorized')), isFalse);
      expect(SyncPolicy.isAuthenticationError(ApiException(401, 'unauthorized')), isTrue);
      expect(SyncPolicy.isAuthenticationError(ApiException(403, 'forbidden')), isFalse);
      expect(SyncPolicy.isPermanentError(ApiException(429, 'rate limited')), isFalse);
      expect(SyncPolicy.isPermanentError(ApiException(409, 'conflict')), isTrue);
      expect(SyncPolicy.isPermanentError(ApiException(422, 'invalid')), isTrue);
    });

    test('classifies server and network errors as retryable', () {
      expect(SyncPolicy.isPermanentError(ApiException(500, 'server error')), isFalse);
      expect(SyncPolicy.isPermanentError(ApiException(0, 'network')), isFalse);
      expect(SyncPolicy.isPermanentError(Exception('network')), isFalse);
    });

    test('requires sync cursor progress when more changes remain', () {
      expect(SyncPolicy.hasValidCursorProgress(10, 11, true), isTrue);
      expect(SyncPolicy.hasValidCursorProgress(10, 10, true), isFalse);
      expect(SyncPolicy.hasValidCursorProgress(10, 10, false), isTrue);
    });

    test('rolls back and safely reapplies optimistic stock changes', () {
      expect(SyncPolicy.stockAfterRollback(8, -3), 11);
      expect(SyncPolicy.stockAfterRollback(8, 3), 5);
      expect(SyncPolicy.canReapplyStockChange(5, -3), isTrue);
      expect(SyncPolicy.canReapplyStockChange(2, -3), isFalse);
      expect(SyncPolicy.canReapplyStockChange(5, 3), isTrue);
    });

    test('uses bounded exponential-style retry windows', () {
      expect(SyncPolicy.retryDelay(1), const Duration(seconds: 15));
      expect(SyncPolicy.retryDelay(2), const Duration(minutes: 1));
      expect(SyncPolicy.retryDelay(4), const Duration(minutes: 5));
      expect(SyncPolicy.retryDelay(7), const Duration(minutes: 15));
      expect(SyncPolicy.retryDelay(100), const Duration(minutes: 15));
    });
  });
}
