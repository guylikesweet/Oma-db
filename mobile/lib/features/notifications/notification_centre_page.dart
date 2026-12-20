import 'package:flutter/material.dart';

import '../../brand_loader.dart';
import '../../core/network_errors.dart';
import '../../data/api_client.dart';
import '../../data/sync_repository.dart';
import '../../chat_page.dart';
import '../shipping/batches_page.dart';
import '../shipping/deliveries_page.dart';

class NotificationCentrePage extends StatefulWidget {
  const NotificationCentrePage({
    super.key,
    required this.api,
    required this.repo,
  });

  final ApiClient api;
  final SyncRepository repo;

  @override
  State<NotificationCentrePage> createState() => _NotificationCentrePageState();
}

class _NotificationCentrePageState extends State<NotificationCentrePage> {
  List<Map<String, dynamic>> _items = [];
  int _unreadCount = 0;
  int? _nextCursor;
  bool _loading = true;
  bool _loadingMore = false;
  bool _markingAll = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool append = false}) async {
    if (append) {
      if (_loadingMore || _nextCursor == null) return;
      setState(() => _loadingMore = true);
    } else if (mounted) {
      setState(() {
        _loading = _items.isEmpty;
        _error = null;
      });
    }

    try {
      final result = await widget.api.notifications(
        limit: 40,
        beforeId: append ? _nextCursor : null,
      );
      final incoming = (result['items'] as List? ?? const [])
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
      if (!mounted) return;
      setState(() {
        _items = append ? [..._items, ...incoming] : incoming;
        _unreadCount = (result['unread_count'] as num?)?.toInt() ?? 0;
        _nextCursor = (result['next_cursor'] as num?)?.toInt();
        _error = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = userFacingError(error));
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadingMore = false;
        });
      }
    }
  }

  Future<void> _markRead(Map<String, dynamic> item) async {
    if (item['is_read'] == true) return;
    final id = (item['id'] as num?)?.toInt();
    if (id == null) return;
    final previous = List<Map<String, dynamic>>.from(_items);
    final previousUnreadCount = _unreadCount;
    setState(() {
      _items = _items.map((row) => row['id'] == id
          ? {...row, 'is_read': true}
          : row).toList();
      _unreadCount = (_unreadCount - 1).clamp(0, 1 << 30).toInt();
    });
    try {
      await widget.api.markNotificationRead(id);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _items = previous;
        _unreadCount = previousUnreadCount;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(userFacingError(error))),
      );
    }
  }

  Future<void> _markAllRead() async {
    if (_unreadCount == 0 || _markingAll) return;
    setState(() => _markingAll = true);
    try {
      await widget.api.markAllNotificationsRead();
      if (!mounted) return;
      setState(() {
        _items = _items.map((row) => {...row, 'is_read': true}).toList();
        _unreadCount = 0;
      });
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(userFacingError(error))),
        );
      }
    } finally {
      if (mounted) setState(() => _markingAll = false);
    }
  }

  Future<void> _open(Map<String, dynamic> item) async {
    await _markRead(item);
    if (!mounted) return;
    final data = item['data'] is Map
        ? Map<String, dynamic>.from(item['data'] as Map)
        : <String, dynamic>{};
    final type = (item['event_type'] ?? '').toString();
    if (type == 'chat_message' || type == 'chat_reaction') {
      final messageId = int.tryParse('${data['chat_message_id'] ?? ''}');
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ChatPage(
            api: widget.api,
            initialMessageId: messageId,
          ),
        ),
      );
    } else if (type == 'batch_arrival') {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => BatchesPage(
            api: widget.api,
            repo: widget.repo,
          ),
        ),
      );
    } else if (type.startsWith('delivery')) {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => DeliveriesPage(
            api: widget.api,
            repo: widget.repo,
          ),
        ),
      );
    }
  }

  String _timeLabel(dynamic value) {
    final date = DateTime.tryParse(value?.toString() ?? '');
    if (date == null) return '';
    final local = date.toLocal();
    final now = DateTime.now();
    if (local.year == now.year && local.month == now.month && local.day == now.day) {
      return 'Today · ${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
    }
    return '${local.day.toString().padLeft(2, '0')}/${local.month.toString().padLeft(2, '0')}/${local.year}';
  }

  IconData _iconFor(String type) {
    if (type.startsWith('chat')) return Icons.forum_outlined;
    if (type.contains('batch') || type.contains('arrival')) return Icons.inventory_2_outlined;
    if (type.startsWith('delivery')) return Icons.local_shipping_outlined;
    if (type.contains('sale') || type.contains('payment')) return Icons.receipt_long_outlined;
    return Icons.notifications_outlined;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Notifications'),
        actions: [
          if (_unreadCount > 0)
            TextButton.icon(
              onPressed: _markingAll ? null : _markAllRead,
              icon: _markingAll
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.done_all_rounded, size: 18),
              label: const Text('Mark all read'),
            ),
        ],
      ),
      body: _loading
          ? const Center(child: BrandLoader())
          : _error != null && _items.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.cloud_off_rounded, size: 40, color: scheme.error),
                        const SizedBox(height: 12),
                        const Text('Notifications could not be loaded',
                          style: TextStyle(fontWeight: FontWeight.w900)),
                        const SizedBox(height: 6),
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          onPressed: _load,
                          icon: const Icon(Icons.refresh_rounded),
                          label: const Text('Try again'),
                        ),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: _items.isEmpty
                      ? ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.all(24),
                          children: const [
                            SizedBox(height: 90),
                            Icon(Icons.notifications_none_rounded, size: 48),
                            SizedBox(height: 12),
                            Center(child: Text('You’re all caught up.',
                              style: TextStyle(fontWeight: FontWeight.w900))),
                            SizedBox(height: 5),
                            Center(child: Text('New business and team alerts will appear here.',
                              textAlign: TextAlign.center)),
                          ],
                        )
                      : ListView.builder(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(14, 12, 14, 28),
                          itemCount: _items.length + (_nextCursor != null ? 1 : 0),
                          itemBuilder: (context, index) {
                            if (index == _items.length) {
                              return Padding(
                                padding: const EdgeInsets.symmetric(vertical: 12),
                                child: Center(
                                  child: OutlinedButton(
                                    onPressed: _loadingMore ? null : () => _load(append: true),
                                    child: _loadingMore
                                        ? const SizedBox(
                                            width: 18,
                                            height: 18,
                                            child: CircularProgressIndicator(strokeWidth: 2),
                                          )
                                        : const Text('Load older notifications'),
                                  ),
                                ),
                              );
                            }
                            final item = _items[index];
                            final read = item['is_read'] == true;
                            final type = (item['event_type'] ?? '').toString();
                            final status = (item['status'] ?? '').toString();
                            return Card(
                              margin: const EdgeInsets.only(bottom: 9),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(18),
                                onTap: () => _open(item),
                                child: Padding(
                                  padding: const EdgeInsets.all(14),
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Container(
                                        width: 42,
                                        height: 42,
                                        decoration: BoxDecoration(
                                          color: scheme.primary.withValues(alpha: .1),
                                          borderRadius: BorderRadius.circular(13),
                                        ),
                                        child: Icon(_iconFor(type), color: scheme.primary),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Expanded(
                                                  child: Text(
                                                    (item['title'] ?? 'Notification').toString(),
                                                    style: TextStyle(
                                                      fontWeight: read ? FontWeight.w600 : FontWeight.w900,
                                                      color: scheme.onSurface,
                                                    ),
                                                  ),
                                                ),
                                                if (!read)
                                                  Container(
                                                    width: 8,
                                                    height: 8,
                                                    decoration: BoxDecoration(
                                                      color: scheme.primary,
                                                      shape: BoxShape.circle,
                                                    ),
                                                  ),
                                              ],
                                            ),
                                            const SizedBox(height: 5),
                                            Text(
                                              (item['body'] ?? '').toString(),
                                              style: TextStyle(
                                                fontSize: 12,
                                                height: 1.35,
                                                color: scheme.onSurfaceVariant,
                                              ),
                                            ),
                                            const SizedBox(height: 8),
                                            Wrap(
                                              spacing: 8,
                                              runSpacing: 4,
                                              children: [
                                                Text(
                                                  _timeLabel(item['created_at']),
                                                  style: TextStyle(fontSize: 10, color: scheme.onSurfaceVariant),
                                                ),
                                                Text(
                                                  status.toUpperCase(),
                                                  style: TextStyle(
                                                    fontSize: 9,
                                                    letterSpacing: .5,
                                                    fontWeight: FontWeight.w900,
                                                    color: status == 'failed'
                                                        ? scheme.error
                                                        : scheme.onSurfaceVariant,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                ),
    );
  }
}
