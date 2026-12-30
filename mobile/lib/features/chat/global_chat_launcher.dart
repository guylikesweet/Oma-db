import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb, ValueListenable;
import 'package:flutter/material.dart';

import '../../core/push_notifications.dart';
import '../../data/api_client.dart';
import '../../data/app_session.dart';
import '../../data/local_database.dart';
import '../../data/sync_repository.dart';
import '../notifications/notification_centre_page.dart';
import '../shipping/batches_page.dart';
import '../shipping/deliveries_page.dart';
import '../../chat_page.dart';

class GlobalChatLauncher extends StatefulWidget {
  const GlobalChatLauncher({
    super.key,
    required this.api,
    required this.repo,
    required this.collapsed,
    required this.onReveal,
  });
  final ApiClient api;
  final SyncRepository repo;
  final ValueListenable<bool> collapsed;
  final VoidCallback onReveal;

  @override
  State<GlobalChatLauncher> createState() => _GlobalChatLauncherState();
}

class _GlobalChatLauncherState extends State<GlobalChatLauncher>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const _lastReadKey = 'team_chat_last_read_id';

  bool open = false;
  int unreadCount = 0;
  int? _latestMessageId;
  bool _initialised = false;
  int? _pendingChatMessageId;
  Timer? _poller;
  bool _isForeground = true;
  int _consecutivePollFailures = 0;
  bool _pollInFlight = false;
  int? _pendingNotificationId;
  late final AnimationController _pulseController;
  VoidCallback? _pushListener;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _scheduleUnreadPoll();
    unawaited(_checkForUnreadMessages());
    _pushListener = () => _handlePushRequest(
          OmaPushNotifications.chatOpenRequest.value,
        );
    OmaPushNotifications.chatOpenRequest.addListener(_pushListener!);
    _handlePushRequest(OmaPushNotifications.chatOpenRequest.value);
    if (kIsWeb) {
      final messageId = Uri.base.queryParameters['chat_message_id'];
      if (messageId != null && messageId.isNotEmpty) {
        _pendingChatMessageId = int.tryParse(messageId);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !open) _openChat();
        });
      }
    }
  }

  void _handlePushRequest(Map<String, dynamic>? data) {
    if (!mounted || data == null) return;
    final type = data['type']?.toString() ?? '';
    if (type.isEmpty) return;
    final notificationId = int.tryParse('${data['notification_id'] ?? ''}');
    OmaPushNotifications.chatOpenRequest.value = null;
    if (type == 'chat_message' || type == 'chat_reaction') {
      _pendingChatMessageId = int.tryParse('${data['chat_message_id'] ?? ''}');
      _pendingNotificationId = notificationId;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !open) _openChat();
      });
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_openPushDestination(type, notificationId));
    });
  }

  Future<void> _openPushDestination(String type, int? notificationId) async {
    if (notificationId != null) {
      try {
        await widget.api.markNotificationRead(notificationId);
      } catch (_) {
        // Navigation should remain available if the inbox is temporarily offline.
      }
    }
    if (!mounted) return;
    if (type == 'batch_arrival') {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => BatchesPage(
            api: widget.api,
            repo: widget.repo,
            isAdmin: AppSession.isAdmin,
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
    } else {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => NotificationCentrePage(
            api: widget.api,
            repo: widget.repo,
          ),
        ),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poller?.cancel();
    if (_pushListener != null) {
      OmaPushNotifications.chatOpenRequest.removeListener(_pushListener!);
    }
    _pulseController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _isForeground = true;
      unawaited(_checkForUnreadMessages());
      _scheduleUnreadPoll();
    } else {
      _isForeground = false;
      _poller?.cancel();
      _poller = null;
    }
  }

  void _scheduleUnreadPoll() {
    _poller?.cancel();
    if (!mounted || !_isForeground || open) return;
    final seconds = _consecutivePollFailures == 0
        ? 4
        : _consecutivePollFailures == 1
            ? 8
            : _consecutivePollFailures == 2
                ? 16
                : 30;
    _poller = Timer(Duration(seconds: seconds), () async {
      await _checkForUnreadMessages();
      _scheduleUnreadPoll();
    });
  }

  Future<void> _checkForUnreadMessages() async {
    if (open || !_isForeground || _pollInFlight) return;
    _pollInFlight = true;
    try {
      final rows = (await widget.api.chatMessages(limit: 100))
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
      _consecutivePollFailures = 0;
      if (!mounted || rows.isEmpty) return;

      rows.sort(
        (a, b) => (int.tryParse('${a['id']}') ?? 0)
            .compareTo(int.tryParse('${b['id']}') ?? 0),
      );

      final latest = int.tryParse('${rows.last['id']}');
      if (latest == null) return;

      final stored = await LocalDatabase.instance.getMeta(_lastReadKey);
      final lastRead = int.tryParse(stored ?? '');

      if (!_initialised && lastRead == null) {
        await LocalDatabase.instance.setMeta(_lastReadKey, '$latest');
        if (!mounted) return;
        setState(() {
          _latestMessageId = latest;
          unreadCount = 0;
          _initialised = true;
        });
        return;
      }

      final effectiveLastRead = lastRead ?? 0;
      final unreadRows = rows.where((message) {
        final id = int.tryParse('${message['id']}') ?? 0;
        final senderId = int.tryParse('${message['sender_user_id']}');
        return id > effectiveLastRead && senderId != AppSession.userId;
      }).toList();

      final nextCount = unreadRows.length;
      final hadNewerMessage = _latestMessageId != null &&
          latest > _latestMessageId!;

      if (!mounted) return;
      setState(() {
        _latestMessageId = latest;
        unreadCount = nextCount;
        _initialised = true;
      });

      if ((hadNewerMessage || nextCount > 0) &&
          !_pulseController.isAnimating) {
        _pulseController.repeat(reverse: true);
      } else if (nextCount == 0) {
        _pulseController.stop();
        _pulseController.value = 0;
      }
    } catch (_) {
      _consecutivePollFailures =
          (_consecutivePollFailures + 1).clamp(0, 5).toInt();
    } finally {
      _pollInFlight = false;
    }
  }

  Future<void> _markChatRead() async {
    try {
      final rows = (await widget.api.chatMessages(limit: 100))
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
      if (rows.isEmpty) return;

      rows.sort(
        (a, b) => (int.tryParse('${a['id']}') ?? 0)
            .compareTo(int.tryParse('${b['id']}') ?? 0),
      );

      final latest = int.tryParse('${rows.last['id']}');
      if (latest == null) return;

      await LocalDatabase.instance.setMeta(_lastReadKey, '$latest');
      if (!mounted) return;
      setState(() {
        _latestMessageId = latest;
        unreadCount = 0;
      });
      _pulseController.stop();
      _pulseController.value = 0;
    } catch (_) {}
  }

  Future<void> _openChat() async {
    widget.onReveal();
    _poller?.cancel();
    _poller = null;
    setState(() => open = true);
    await _markChatRead();
    final notificationId = _pendingNotificationId;
    _pendingNotificationId = null;
    if (notificationId != null) {
      try {
        await widget.api.markNotificationRead(notificationId);
      } catch (_) {
        // Keep opening chat even if inbox read state cannot sync right now.
      }
    }

    final targetMessageId = _pendingChatMessageId;
    _pendingChatMessageId = null;

    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close team chat',
      barrierColor: Colors.black.withValues(alpha: .35),
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (context, animation, secondaryAnimation) {
        final mobile = MediaQuery.sizeOf(context).width < 700;
        final chat = ChatPage(api: widget.api, initialMessageId: targetMessageId);
        if (mobile) {
          return Material(
            color: Theme.of(context).scaffoldBackgroundColor,
            child: SafeArea(child: chat),
          );
        }
        return SafeArea(
          child: Align(
            alignment: Alignment.bottomRight,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Material(
                color: Colors.transparent,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: 560,
                    maxHeight: MediaQuery.sizeOf(context).height * .88,
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(22),
                    child: chat,
                  ),
                ),
              ),
            ),
          ),
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: .94, end: 1).animate(curved),
            alignment: Alignment.bottomRight,
            child: child,
          ),
        );
      },
    );

    if (mounted) {
      setState(() => open = false);
      await _markChatRead();
      unawaited(_checkForUnreadMessages());
      _scheduleUnreadPoll();
    }
  }

  Widget _chatIcon(ColorScheme scheme) => Stack(
        clipBehavior: Clip.none,
        children: [
          const Icon(Icons.forum_rounded),
          if (unreadCount > 0)
            Positioned(
              right: -10,
              top: -11,
              child: Container(
                constraints: const BoxConstraints(minWidth: 22),
                height: 22,
                padding: const EdgeInsets.symmetric(horizontal: 5),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: scheme.secondary,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: unreadCount > 0 ? scheme.primary : scheme.surface,
                    width: 2,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: scheme.secondary.withValues(alpha: .35),
                      blurRadius: 8,
                    ),
                  ],
                ),
                child: Text(
                  unreadCount > 99 ? '99+' : '$unreadCount',
                  style: TextStyle(
                    color: scheme.onSecondary,
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return ValueListenableBuilder<bool>(
      valueListenable: widget.collapsed,
      builder: (context, isCollapsed, _) => AnimatedPositioned(
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
        right: isCollapsed ? -14 : 18,
        bottom: 94,
        child: AnimatedBuilder(
          animation: _pulseController,
          builder: (context, child) {
            final pulse = _pulseController.value;
            return Transform.scale(
              scale: unreadCount > 0 ? 1 + pulse * .055 : 1,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  boxShadow: unreadCount > 0
                      ? [
                          BoxShadow(
                            color: scheme.primary.withValues(alpha: .28 + pulse * .30),
                            blurRadius: 12 + pulse * 14,
                            spreadRadius: 2 + pulse * 3,
                          ),
                        ]
                      : const [],
                ),
                child: child,
              ),
            );
          },
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: ScaleTransition(scale: animation, child: child),
            ),
            child: isCollapsed
                ? FloatingActionButton(
                    key: const ValueKey('team-chat-compact'),
                    heroTag: 'global-team-chat-compact',
                    onPressed: open ? null : _openChat,
                    backgroundColor: unreadCount > 0 ? scheme.primary : scheme.primaryContainer,
                    foregroundColor: unreadCount > 0 ? scheme.onPrimary : scheme.onPrimaryContainer,
                    tooltip: unreadCount > 0 ? '$unreadCount unread team chat messages' : 'Open team chat',
                    child: _chatIcon(scheme),
                  )
                : FloatingActionButton.extended(
                    key: const ValueKey('team-chat-expanded'),
                    heroTag: 'global-team-chat-expanded',
                    onPressed: open ? null : _openChat,
                    backgroundColor: unreadCount > 0 ? scheme.primary : scheme.primaryContainer,
                    foregroundColor: unreadCount > 0 ? scheme.onPrimary : scheme.onPrimaryContainer,
                    icon: _chatIcon(scheme),
                    label: Text(
                      unreadCount > 0
                          ? (unreadCount == 1 ? 'New chat' : 'New chats')
                          : 'Team chat',
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

