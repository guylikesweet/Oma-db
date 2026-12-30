/// Pure local-queue safety rules shared by the database and sync layer.
/// This file deliberately has no API-client dependency so the database layer
/// does not create a circular import through ApiClient.
class SyncQueuePolicy {
  const SyncQueuePolicy._();

  static const List<String> bootstrapBlockingStatuses = <String>[
    'pending',
    'retry',
    'failed',
    'auth_required',
  ];

  static bool canReplaceServerSnapshot(Iterable<String> queueStatuses) =>
      !queueStatuses.any(bootstrapBlockingStatuses.contains);

  static bool canAdoptUnownedQueue({
    required bool hasUnownedPending,
    required bool hasForeignPending,
  }) =>
      !hasUnownedPending && !hasForeignPending;
}
