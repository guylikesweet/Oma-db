import 'api_client.dart';
import 'sync_queue_policy.dart';

class SyncPolicy {
  const SyncPolicy._();

  static const List<String> bootstrapBlockingStatuses =
      SyncQueuePolicy.bootstrapBlockingStatuses;

  static bool canReplaceServerSnapshot(Iterable<String> queueStatuses) =>
      SyncQueuePolicy.canReplaceServerSnapshot(queueStatuses);

  static bool canAdoptUnownedQueue({
    required bool hasUnownedPending,
    required bool hasForeignPending,
  }) => SyncQueuePolicy.canAdoptUnownedQueue(
        hasUnownedPending: hasUnownedPending,
        hasForeignPending: hasForeignPending,
      );

  static bool isPreviouslyVerifiedAccount({
    required int? storedAccountId,
    required int targetAccountId,
  }) => SyncQueuePolicy.isPreviouslyVerifiedAccount(
        storedAccountId: storedAccountId,
        targetAccountId: targetAccountId,
      );

  static bool isAuthenticationError(Object error) {
    return error is ApiException && error.statusCode == 401;
  }

  static bool isPermanentError(Object error) {
    if (error is ApiException) {
      return const {400, 403, 404, 409, 410, 422}.contains(error.statusCode);
    }
    return false;
  }

  /// Reverses a local optimistic stock delta after the server rejects it.
  static int stockAfterRollback(int currentStock, int optimisticChange) =>
      currentStock - optimisticChange;

  /// A manual retry may reapply a previously rolled-back delta only when it
  /// will not make the locally cached inventory negative.
  static bool canReapplyStockChange(int currentStock, int changeQty) =>
      currentStock + changeQty >= 0;

  /// A paginated sync must advance its cursor whenever the server says more
  /// changes remain; otherwise a malformed response could trap the client in
  /// an infinite download loop.
  static bool hasValidCursorProgress(int current, int next, bool hasMore) =>
      !hasMore || next > current;

  /// Replaces one temporary offline sale ID in every queued sale reference.
  /// A delivery may contain several unsynced sales, so reconciliation must
  /// update its sale_ids list even when it has no single local_sale_id owner.
  static bool rebindSaleReferences(
    Map<String, dynamic> payload,
    int localSaleId,
    int serverSaleId,
  ) {
    var changed = false;
    final directSaleId = int.tryParse('${payload['sale_id'] ?? ''}');
    if (directSaleId == localSaleId) {
      payload['sale_id'] = serverSaleId;
      changed = true;
    }
    final saleIds = payload['sale_ids'];
    if (saleIds is List) {
      final rebound = saleIds.map((value) {
        if (int.tryParse('$value') == localSaleId) {
          changed = true;
          return serverSaleId;
        }
        return value;
      }).toList();
      if (changed) payload['sale_ids'] = rebound;
    }
    return changed;
  }

  static Duration retryDelay(int attempts) {
    if (attempts <= 1) return const Duration(seconds: 15);
    if (attempts <= 3) return const Duration(minutes: 1);
    if (attempts <= 6) return const Duration(minutes: 5);
    return const Duration(minutes: 15);
  }
}
