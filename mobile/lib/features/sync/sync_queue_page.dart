import 'package:flutter/material.dart';

import '../../brand_loader.dart';
import '../../data/local_database.dart';
import '../../data/app_session.dart';
import '../../data/sync_repository.dart';

class SyncQueuePage extends StatefulWidget {
  const SyncQueuePage({
    super.key,
    required this.repo,
    required this.local,
  });

  final SyncRepository repo;
  final LocalDatabase local;

  @override
  State<SyncQueuePage> createState() =>
      _SyncQueuePageState();
}

class _SyncQueuePageState
    extends State<SyncQueuePage> {
  Future<List<Map<String, dynamic>>> load() async {
    final accountId = AppSession.userId ??
        int.tryParse(await widget.local.getMeta('sync_account_id') ?? '');
    if (accountId == null) return [];
    return (await widget.local.db).query(
      'sync_queue',
      where: 'account_id = ?',
      whereArgs: [accountId],
      orderBy: 'local_id DESC',
      limit: 100,
    );
  }

  Future<void> retry() async {
    await widget.repo.retryFailed();

    if (mounted) setState(() {});
  }

  Future<void> discardFailedSale(Map<String, dynamic> row) async {
    final localSaleId = row['local_sale_id'] as int?;
    final operationId = row['operation_id']?.toString();
    if (localSaleId == null || operationId == null || operationId.isEmpty) {
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Discard failed sale?'),
        content: const Text(
          'This removes the unsynced sale from this device. If it was a stocked sale, the locally reserved stock will be restored. The server was not able to accept this sale.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    await widget.local.removeLocalSaleAndRestoreStock(localSaleId);
    await widget.local.deleteSyncOperation(operationId);

    if (mounted) {
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Failed sale discarded and local stock restored where applicable.',
          ),
        ),
      );
    }
  }

  Widget _syncQueueHero(BuildContext context, int count) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: scheme.primaryContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          Icon(Icons.sync_rounded, color: scheme.onPrimaryContainer, size: 30),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Offline operations', style: TextStyle(
                  color: scheme.onPrimaryContainer,
                  fontSize: 17,
                  fontWeight: FontWeight.w900,
                )),
                const SizedBox(height: 4),
                Text('$count operation(s) in this device queue',
                  style: TextStyle(color: scheme.onPrimaryContainer, fontSize: 11)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Sync queue'),
          actions: [
            IconButton(
              onPressed: retry,
              icon: const Icon(Icons.replay),
            ),
          ],
        ),
        body: FutureBuilder<
            List<Map<String, dynamic>>>(
          future: load(),
          builder: (_, s) {
            if (!s.hasData) {
              return const Center(
                child: BrandLoader(),
              );
            }

            final rows = s.data!;

            if (rows.isEmpty) {
              return ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                children: [
                  _syncQueueHero(context, 0),
                  const SizedBox(height: 18),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 18),
                      child: Column(children: [
                        Icon(Icons.cloud_done_rounded,
                          size: 38, color: Theme.of(context).colorScheme.primary),
                        const SizedBox(height: 10),
                        const Text('Everything is up to date',
                          style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
                        const SizedBox(height: 4),
                        Text('There are no local operations waiting to sync.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant,
                            fontSize: 12)),
                      ]),
                    ),
                  ),
                ],
              );
            }

            return ListView.builder(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 24),
              itemCount: rows.length + 1,
              itemBuilder: (_, i) {
                if (i == 0) return _syncQueueHero(context, rows.length);
                final x = rows[i - 1];
                final status =
                    x['status']?.toString() ?? '';

                return Card(
                  margin: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 5,
                  ),
                  child: ListTile(
                    leading: Icon(
                      status == 'failed'
                          ? Icons.error_outline
                          : status == 'auth_required'
                              ? Icons.lock_clock_rounded
                              : status == 'synced'
                                  ? Icons.cloud_done
                                  : Icons.cloud_upload,
                    ),
                    title: Text(
                      x['operation_type']
                              ?.toString() ??
                          'Operation',
                    ),
                    subtitle: Text(
                      [
                        status == 'auth_required'
                            ? 'Sign in again to resume this safely saved operation'
                            : status,
                        'attempts: ${x['attempts']}',
                        if ('${x['last_error'] ?? ''}'
                            .isNotEmpty)
                          x['last_error'],
                      ].join(' • '),
                    ),
                    trailing: status == 'failed' &&
                            x['operation_type'] == 'create_sale' &&
                            x['local_sale_id'] != null
                        ? IconButton(
                            tooltip: 'Discard failed sale',
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () => discardFailedSale(x),
                          )
                        : null,
                  ),
                );
              },
            );
          },
        ),
      );
}
