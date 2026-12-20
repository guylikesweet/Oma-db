import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:just_audio/just_audio.dart';
import 'package:record/record.dart';
import 'package:share_plus/share_plus.dart';

import 'brand_loader.dart';
import 'core/network_errors.dart';
import 'data/api_client.dart';
import 'data/app_session.dart';
import 'services/annie_local_ai.dart';
import 'annie_private_chat_page.dart';

class ChatPage extends StatefulWidget {
  const ChatPage({super.key, required this.api, this.initialMessageId});

  final ApiClient api;
  final int? initialMessageId;

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> with WidgetsBindingObserver {
  final TextEditingController composer = TextEditingController();
  final ScrollController scroll = ScrollController();
  final ImagePicker picker = ImagePicker();
  final AudioRecorder audioRecorder = AudioRecorder();
  Uint8List? attachmentBytes;
  String? attachmentName;
  Uint8List? audioDraftBytes;
  String? audioDraftName;
  bool recordingAudio = false;
  int recordingSeconds = 0;
  Timer? recordingTimer;
  StreamSubscription<Uint8List>? audioStreamSubscription;
  final List<Uint8List> audioChunks = [];
  bool emojiOpen = false;
  final Map<int, Uint8List> photoCache = {};
  final Map<int, Uint8List> avatarCache = {};
  final Map<int, GlobalKey> messageKeys = {};
  static const emojiChoices = <String>[
    '😀','😂','😍','🥰','😎','😭','😅','😮','😢','😡',
    '👍','👎','👏','🙌','🙏','❤️','🔥','🎉','💯','✅',
    '👀','🤝','💪','🚀','⭐','🤣','😊','😉','😘','🤔',
    '😴','🥳','🤩','😇','😱','🤗','🫡','❤️‍🔥','🎯','📦',
  ];

  List<Map<String, dynamic>> messages = [];
  List<Map<String, dynamic>> users = [];
  List<Map<String, dynamic>> _readCursors = [];
  int? _lastReadSentId;
  DateTime? _lastReadCursorRefresh;
  bool _readReceiptRequestInFlight = false;
  Map<String, dynamic>? replyTo;
  bool loading = true;
  int _sendingCount = 0;
  bool _annieBusy = false;
  String _annieDraft = '';
  Future<void> _annieQueue = Future<void>.value();

  bool get sending => _sendingCount > 0;
  String? error;
  int _localSequence = 0;
  Timer? poller;
  bool _isForeground = true;
  bool _loadInFlight = false;
  int _consecutiveLoadFailures = 0;
  List<Map<String, dynamic>> mentionOptions = [];
  bool mentionOpen = false;
  bool _initialMessageHandled = false;
  bool _loadingOlder = false;
  bool _hasOlderMessages = true;
  bool _showTeamIntro = true;
  Timer? _teamIntroTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    composer.addListener(_onComposerChanged);
    scroll.addListener(_onScrollChanged);
    load();
    _loadMentionUsers();
    _scheduleNextPoll();
    _teamIntroTimer = Timer(const Duration(seconds: 7), () {
      if (mounted) setState(() => _showTeamIntro = false);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    poller?.cancel();
    poller = null;
    _teamIntroTimer?.cancel();
    composer.removeListener(_onComposerChanged);
    scroll.removeListener(_onScrollChanged);
    composer.dispose();
    scroll.dispose();
    recordingTimer?.cancel();
    audioStreamSubscription?.cancel();
    audioRecorder.dispose();
    super.dispose();
  }

  void _onScrollChanged() {
    if (!scroll.hasClients || _loadingOlder || !_hasOlderMessages) return;
    if (scroll.position.pixels > 120 || messages.isEmpty) return;
    final numericIds = messages.map((m) => _asInt(m['id'])).whereType<int>();
    if (numericIds.isEmpty) return;
    _loadOlder(numericIds.reduce((a, b) => a < b ? a : b));
  }

  Future<void> _loadOlder(int beforeId) async {
    if (_loadingOlder || !_hasOlderMessages || !mounted) return;
    _loadingOlder = true;
    try {
      final olderRaw = await widget.api.chatMessages(limit: 100, beforeId: beforeId);
      final older = olderRaw.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
      if (!mounted) return;
      if (older.isEmpty) { _hasOlderMessages = false; return; }
      final existingIds = messages.map((m) => '${m['id']}').toSet();
      final additions = older.where((m) => !existingIds.contains('${m['id']}')).toList();
      if (additions.isEmpty) { _hasOlderMessages = older.length >= 100; return; }
      final oldHeight = scroll.position.maxScrollExtent;
      final oldOffset = scroll.position.pixels;
      setState(() {
        messages = [...additions, ...messages]..sort((a, b) => (_asInt(a['id']) ?? 0).compareTo(_asInt(b['id']) ?? 0));
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !scroll.hasClients) return;
        scroll.jumpTo(oldOffset + (scroll.position.maxScrollExtent - oldHeight));
      });
      _hasOlderMessages = older.length >= 100;
    } catch (_) {
      // Older history is non-critical; keep the current timeline usable.
    } finally {
      _loadingOlder = false;
    }
  }

  bool _isLocalMessage(Map<String, dynamic> message) {
    return '${message['id'] ?? ''}'.startsWith('local-');
  }

  void _scheduleNextPoll() {
    poller?.cancel();
    if (!mounted || !_isForeground) return;
    final seconds = _consecutiveLoadFailures == 0 ? 3 : (_consecutiveLoadFailures < 3 ? 6 : 15);
    poller = Timer(Duration(seconds: seconds), () async {
      await load(silent: true);
      _scheduleNextPoll();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _isForeground = true;
      unawaited(load(silent: true));
      _scheduleNextPoll();
    } else {
      _isForeground = false;
      poller?.cancel();
      poller = null;
    }
  }

  Future<void> _refreshReadReceipts(int latestMessageId) async {
    if (_readReceiptRequestInFlight || !mounted || !_isForeground) return;
    _readReceiptRequestInFlight = true;
    try {
      if (_lastReadSentId == null || latestMessageId > _lastReadSentId!) {
        await widget.api.markChatRead(latestMessageId);
        _lastReadSentId = latestMessageId;
      }
      final now = DateTime.now();
      if (_lastReadCursorRefresh == null ||
          now.difference(_lastReadCursorRefresh!) >= const Duration(seconds: 8)) {
        final raw = await widget.api.chatReadCursors();
        if (!mounted) return;
        setState(() {
          _readCursors = raw
              .whereType<Map>()
              .map((row) => Map<String, dynamic>.from(row))
              .toList();
        });
        _lastReadCursorRefresh = now;
      }
    } catch (_) {
      // Read receipts are secondary; message sending and reading stay usable.
    } finally {
      _readReceiptRequestInFlight = false;
    }
  }

  Future<void> load({bool silent = false}) async {
    if (_loadInFlight) return;
    _loadInFlight = true;
    try {
      // Opening chat must not wait for the team directory. The message
      // timeline is the critical path; the directory is loaded independently
      // for mentions and avatars.
      final rawMessages = await widget.api.chatMessages(limit: 100);
      final serverMessages = rawMessages
          .whereType<Map>()
          .map((message) => Map<String, dynamic>.from(message))
          .toList();
      // The first page establishes whether older history exists. Once
      // pagination has reached the beginning, polling must not reset that
      // state and repeatedly request the same empty page.
      if (messages.isEmpty) {
        _hasOlderMessages = serverMessages.length >= 100;
      }

      // Polling returns only the newest page. Preserve already-loaded older
      // history instead of replacing it, otherwise every poll would silently
      // discard messages fetched by _loadOlder().
      final oldestServerId = serverMessages
          .map((message) => _asInt(message['id']))
          .whereType<int>()
          .fold<int?>(null, (oldest, id) => oldest == null || id < oldest ? id : oldest);

      final preservedOlderMessages = oldestServerId == null
          ? messages.where((message) => !_isLocalMessage(message)).toList()
          : messages
              .where((message) {
                final id = _asInt(message['id']);
                return id != null && id < oldestServerId;
              })
              .toList();

      // Polling must never make an optimistic bubble disappear while a
      // request is still in flight (or after a failed send).
      final localMessages = messages
          .where(_isLocalMessage)
          .toList();

      final serverIds = serverMessages
          .map((message) => '${message['id'] ?? ''}')
          .toSet();

      final nextMessages = [
        ...preservedOlderMessages.where(
          (message) => !serverIds.contains('${message['id'] ?? ''}'),
        ),
        ...serverMessages,
        ...localMessages.where(
          (message) => !serverIds.contains('${message['id'] ?? ''}'),
        ),
      ]..sort(
          (a, b) => (_asInt(a['id']) ?? 0).compareTo(_asInt(b['id']) ?? 0),
        );

      final previousLastId =
          messages.isEmpty ? null : messages.last['id'];
      final wasNearBottom = !scroll.hasClients ||
          scroll.position.maxScrollExtent - scroll.position.pixels <= 120;

      final nextUsers = users;

      _consecutiveLoadFailures = 0;
      if (!mounted) return;

      setState(() {
        messages = nextMessages;
        users = nextUsers;
        loading = false;
        error = null;
      });

      final nextLastId =
          nextMessages.isEmpty ? null : nextMessages.last['id'];
      final latestServerId = serverMessages
          .map((message) => _asInt(message['id']))
          .whereType<int>()
          .fold<int?>(null, (latest, id) => latest == null || id > latest ? id : latest);
      final visibleReadId = widget.initialMessageId ?? latestServerId;
      if (visibleReadId != null && (wasNearBottom || previousLastId == null)) {
        unawaited(_refreshReadReceipts(visibleReadId));
      }

      if (widget.initialMessageId != null && !_initialMessageHandled) {
        final target = widget.initialMessageId!;
        final exists = nextMessages.any((message) => _asInt(message['id']) == target);
        if (exists) {
          _initialMessageHandled = true;
          WidgetsBinding.instance.addPostFrameCallback((_) async {
            if (mounted) await _jumpToMessage(target);
          });
        } else {
          try {
            final targetMessage = await widget.api.chatMessage(target);
            if (!mounted) return;
            final alreadyPresent = messages.any(
              (message) => _asInt(message['id']) == target,
            );
            if (!alreadyPresent) {
              setState(() {
                messages = [
                  ...messages,
                  targetMessage,
                ]..sort(
                    (a, b) => (_asInt(a['id']) ?? 0).compareTo(_asInt(b['id']) ?? 0),
                  );
              });
            }
            _initialMessageHandled = true;
            WidgetsBinding.instance.addPostFrameCallback((_) async {
              if (mounted) await _jumpToMessage(target);
            });
          } catch (_) {
            if (previousLastId == null) {
              _scrollToBottom(animated: false);
            }
          }
        }
      } else if (previousLastId == null) {
        _scrollToBottom(animated: false);
      } else if (nextLastId != previousLastId && wasNearBottom) {
        _scrollToBottom();
      }
    } catch (e) {
      if (!mounted) return;
      var message = userFacingError(e);
      if (e is ApiException &&
          e.statusCode == 503 &&
          AppSession.isAdmin) {
        try {
          final diagnostic = await widget.api.chatDiagnostic();
          message = '${e}\\nDiagnostic: ${jsonEncode(diagnostic)}';
        } catch (_) {
          // Keep the original server error if the protected diagnostic
          // endpoint is itself unavailable.
        }
      }
      _consecutiveLoadFailures = (_consecutiveLoadFailures + 1).clamp(0, 10);
      if (!silent || messages.isEmpty) {
        setState(() {
          loading = false;
          error = message;
        });
      }
    } finally {
      _loadInFlight = false;
    }
  }

  void _scrollToBottom({bool animated = true}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!scroll.hasClients) return;
      final target = scroll.position.maxScrollExtent;
      if (animated) {
        scroll.animateTo(
          target,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      } else {
        scroll.jumpTo(target);
      }
    });
  }

  Future<void> send() async {
    final text = composer.text.trim();
    if (text.isEmpty && attachmentBytes == null && audioDraftBytes == null) return;
    if (attachmentBytes != null && audioDraftBytes != null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Choose either a photo or a voice recording.')));
      return;
    }
    final replyId = replyTo?['id'];
    final localId = 'local-${++_localSequence}';
    final operationId = 'chat-${DateTime.now().microsecondsSinceEpoch}-$_localSequence';
    final localPhoto = attachmentBytes;
    final localPhotoName = attachmentName;
    final localAudio = audioDraftBytes;
    final localAudioName = audioDraftName;
    final asksAnnie = RegExp(r'(?<![A-Za-z0-9_])@annie\b', caseSensitive: false).hasMatch(text);
    final annieQuestion = text.replaceAll(
      RegExp(r'(?<![A-Za-z0-9_])@annie\b', caseSensitive: false),
      '',
    ).trim();
    var useLocalAnnie = asksAnnie && defaultTargetPlatform == TargetPlatform.android;
    if (useLocalAnnie && !AnnieLocalAi.canAnswerWithoutModel(annieQuestion)) {
      try {
        final ai = AnnieLocalAi.instance;
        var freeRamBytes = await ai.deviceFreeRamBytes();
        if (freeRamBytes < 1200 * 1024 * 1024) {
          useLocalAnnie = false;
        } else if (!await ai.isModelDownloaded()) {
          useLocalAnnie = await _confirmAnnieModelDownload();
          if (useLocalAnnie) {
            freeRamBytes = await ai.deviceFreeRamBytes();
            if (freeRamBytes < 1200 * 1024 * 1024) {
              useLocalAnnie = false;
            }
          }
        }
      } catch (_) {
        useLocalAnnie = false;
      }
      if (!useLocalAnnie && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Using Oma’s built-in Annie for this question because the offline model isn’t ready on this phone.')),
        );
      }
    }
    if (!mounted) return;
    final optimistic = <String, dynamic>{
      'id': localId, 'sender_user_id': AppSession.userId,
      'sender_username': AppSession.username.isEmpty ? 'You' : AppSession.displayUsername,
      'content': text, 'created_at': DateTime.now().toIso8601String(),
      'reply_to': replyTo, '_status': 'sending',
      '_attachment_bytes': localPhoto, 'attachment_filename': localPhotoName,
      '_audio_bytes': localAudio, 'audio_filename': localAudioName,
      'audio_mimetype': localAudio == null ? null : 'audio/wav',
      'client_operation_id': operationId,
    };
    setState(() {
      _sendingCount++; messages = [...messages, optimistic]; composer.clear();
      replyTo = null; attachmentBytes = null; attachmentName = null;
      audioDraftBytes = null; audioDraftName = null; emojiOpen = false;
    });
    _scrollToBottom();
    try {
      final sent = await widget.api.sendChatMessage(
        text,
        replyToId: replyId is int ? replyId : int.tryParse('${replyId}'),
        attachmentBase64: localPhoto == null ? null : base64Encode(localPhoto),
        attachmentFilename: localPhotoName,
        audioBase64: localAudio == null ? null : base64Encode(localAudio),
        audioFilename: localAudioName,
        audioMimetype: localAudio == null ? null : 'audio/wav',
        clientOperationId: operationId,
        localAnnie: useLocalAnnie,
      );
      if (!mounted) return;
      setState(() {
        messages = messages.map((message) => message['id'] == localId
          ? <String, dynamic>{...sent, '_status': 'sent'} : message).toList();
        _sendingCount = _sendingCount > 0 ? _sendingCount - 1 : 0;
      });
      _scrollToBottom();

      final sentId = _asInt(sent['id']);
      if (useLocalAnnie && sentId != null) {
        _annieQueue = _annieQueue.then((_) => _answerLocally(sentId, text));
      }
    } catch (e) {
      if (!mounted) return;
      showNetworkError(context, e, onRetry: () => _retryFailedMessage(optimistic));
      setState(() {
        messages = messages.map((message) => message['id'] == localId
          ? <String, dynamic>{...message, '_status': 'failed'} : message).toList();
        _sendingCount = _sendingCount > 0 ? _sendingCount - 1 : 0;
      });
    }
  }

  Future<bool> _confirmAnnieModelDownload() async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Activate Annie AI'),
        content: const Text(
          'Annie uses Qwen2.5 0.5B Instruct (Apache-2.0) and needs a one-time download of about 491 MB. It requires a 64-bit ARM Android 8+ phone. The model is stored on this phone and text generation runs on-device. Live Oma records and saving replies to team chat need an internet connection. If a connection drops during download, Oma automatically retries and resumes from the saved bytes. You can also pause here and resume later from More → Download resources. Annie may use the last securely cached snapshot for this staff account (up to 24 hours), which may be out of date. Mobile data charges may apply.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Not now'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Download model'),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted) return false;

    final progress = ValueNotifier<double>(0);
    var cancelled = false;
    final ai = AnnieLocalAi.instance;
    final dialogFuture = showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Downloading Annie AI'),
        content: ValueListenableBuilder<double>(
          valueListenable: progress,
          builder: (context, value, _) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LinearProgressIndicator(value: value <= 0 ? null : value),
              const SizedBox(height: 12),
              Text('${(value * 100).toStringAsFixed(0)}% • One-time download'),
              const SizedBox(height: 4),
              const Text('If internet drops, the download waits and resumes automatically. Pause to save progress and continue later from More → Download resources.'),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              cancelled = true;
              unawaited(ai.cancelDownload());
              Navigator.pop(dialogContext);
            },
            child: const Text('Pause'),
          ),
        ],
      ),
    );

    var downloaded = false;
    try {
      await ai.downloadModel(onProgress: (value) => progress.value = value);
      downloaded = true;
    } catch (e) {
      if (!cancelled && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Annie model download failed: $e. You can retry.')),
        );
      }
    } finally {
      if (!cancelled && mounted) {
        Navigator.of(context, rootNavigator: true).pop();
      }
      await dialogFuture;
      progress.dispose();
    }
    return downloaded && !cancelled;
  }

  Future<void> _answerLocally(int questionMessageId, String originalText) async {
    if (!mounted) return;
    setState(() => _annieBusy = true);
    try {
      final ai = AnnieLocalAi.instance;
      final question = originalText.replaceAll(
        RegExp(r'(?<![A-Za-z0-9_])@annie\b', caseSensitive: false),
        '',
      ).trim();

      if (question.isEmpty) {
        final reply = await widget.api.saveLocalAnnieReply(
          questionMessageId: questionMessageId,
          content: 'Hi! I’m Annie, your Oma business assistant. What would you like to know?',
        );
        if (!mounted) return;
        setState(() => messages = [...messages, reply]);
        _scrollToBottom();
        return;
      }

      final needsModel = !AnnieLocalAi.canAnswerWithoutModel(question);
      if (needsModel) {
        final freeRamBytes = await ai.deviceFreeRamBytes();
        if (freeRamBytes < 1200 * 1024 * 1024) {
          throw StateError('This phone cannot safely load Annie’s local model right now.');
        }
        if (!await ai.isModelDownloaded()) {
          throw StateError('Annie’s local model is not available on this phone.');
        }
      }

      if (AnnieLocalAi.canAnswerWithoutContext(question)) {
        final quickAnswer = await ai.answer(
          question: question,
          businessContext: const {'staff_role': 'staff'},
        );
        final quickReply = await widget.api.saveLocalAnnieReply(
          questionMessageId: questionMessageId,
          content: quickAnswer,
        );
        if (!mounted) return;
        setState(() => messages = [...messages, quickReply]);
        _scrollToBottom();
        return;
      }

      Map<String, dynamic> businessContext;
      var cachedSnapshot = false;
      try {
        final snapshot = await widget.api.annieBusinessContext(question);
        if (snapshot['user_id']?.toString() != AppSession.userId.toString()) {
          throw ApiException(403, 'The business snapshot does not match the signed-in account.');
        }
        final rawContext = snapshot['context'];
        if (rawContext is! Map) {
          throw StateError('Oma did not return Annie’s business information.');
        }
        businessContext = Map<String, dynamic>.from(rawContext);
        await ai.cacheBusinessContext(
          AppSession.userId.toString(),
          businessContext,
        );
      } catch (error) {
        if (error is ApiException &&
            error.statusCode != 0 &&
            error.statusCode < 500) {
          rethrow;
        }
        final cached = await ai.cachedBusinessContext(
          AppSession.userId.toString(),
        );
        if (cached == null) {
          throw StateError(
            'Connect to Oma once so Annie can load your permitted business records. Her AI model itself runs on this phone.',
          );
        }
        businessContext = cached;
        cachedSnapshot = true;
      }

      if (mounted) setState(() => _annieDraft = '');
      final answer = await ai.answer(
        question: question,
        businessContext: businessContext,
        cachedSnapshot: cachedSnapshot,
        onToken: (token) {
          if (mounted) setState(() => _annieDraft += token);
        },
      );
      final reply = await widget.api.saveLocalAnnieReply(
        questionMessageId: questionMessageId,
        content: answer,
      );
      if (!mounted) return;
      setState(() {
        final replyId = '${reply['id']}';
        if (!messages.any((message) => '${message['id']}' == replyId)) {
          messages = [...messages, reply];
        }
      });
      _scrollToBottom();
    } catch (e) {
      if (mounted) {
        try {
          final fallback = await widget.api.fallbackAnnieAnswer(
            questionMessageId: questionMessageId,
          );
          if (!mounted) return;
          setState(() {
            final fallbackId = '${fallback['id']}';
            if (!messages.any((message) => '${message['id']}' == fallbackId)) {
              messages = [...messages, fallback];
            }
          });
          _scrollToBottom();
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Annie used her built-in Oma answer because the on-device model could not finish this reply.')),
          );
        } catch (_) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Annie could not answer: $e')),
            );
          }
        }
      }
    } finally {
      if (mounted) setState(() { _annieBusy = false; _annieDraft = ''; });
    }
  }

  Future<void> startAudioRecording() async {
    if (recordingAudio) return;
    if (attachmentBytes != null) setState(() { attachmentBytes = null; attachmentName = null; });
    try {
      if (!await audioRecorder.hasPermission()) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Microphone permission is required for voice messages.')));
        return;
      }
      audioChunks.clear();
      final stream = await audioRecorder.startStream(const RecordConfig(
        encoder: AudioEncoder.pcm16bits, sampleRate: 16000, numChannels: 1,
        echoCancel: true, noiseSuppress: true, autoGain: true,
      ));
      audioStreamSubscription = stream.listen((chunk) => audioChunks.add(Uint8List.fromList(chunk)));
      recordingSeconds = 0;
      if (mounted) setState(() => recordingAudio = true);
      recordingTimer?.cancel();
      recordingTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted || !recordingAudio) { timer.cancel(); return; }
        setState(() => recordingSeconds++);
        if (recordingSeconds >= 90) stopAudioRecording();
      });
    } catch (e) {
      audioChunks.clear();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not start recording: $e')));
    }
  }

  Future<void> stopAudioRecording() async {
    if (!recordingAudio) return;
    recordingTimer?.cancel(); recordingTimer = null;
    try {
      await audioRecorder.stop();
      await audioStreamSubscription?.cancel(); audioStreamSubscription = null;
      final raw = <int>[];
      for (final chunk in audioChunks) raw.addAll(chunk);
      audioChunks.clear();
      if (raw.isEmpty) throw StateError('No audio was captured.');
      final wav = _wavFromPcm16(Uint8List.fromList(raw), 16000, 1);
      if (wav.length > 8 * 1024 * 1024) throw StateError('Voice recording is too large. Keep it shorter.');
      if (mounted) setState(() {
        recordingAudio = false;
        audioDraftBytes = wav;
        audioDraftName = 'voice-${DateTime.now().millisecondsSinceEpoch}.wav';
      });
    } catch (e) {
      audioChunks.clear();
      if (mounted) {
        setState(() => recordingAudio = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not finish recording: $e')));
      }
    }
  }

  Future<void> cancelAudioRecording() async {
    recordingTimer?.cancel(); recordingTimer = null;
    try { await audioRecorder.cancel(); } catch (_) {}
    await audioStreamSubscription?.cancel(); audioStreamSubscription = null;
    audioChunks.clear();
    if (mounted) setState(() {
      recordingAudio = false; recordingSeconds = 0; audioDraftBytes = null; audioDraftName = null;
    });
  }

  Uint8List _wavFromPcm16(Uint8List pcm, int sampleRate, int channels) {
    const bytesPerSample = 2;
    final header = ByteData(44);
    void ascii(int offset, String value) {
      for (var i = 0; i < value.length; i++) header.setUint8(offset + i, value.codeUnitAt(i));
    }
    ascii(0, 'RIFF'); header.setUint32(4, 36 + pcm.length, Endian.little);
    ascii(8, 'WAVE'); ascii(12, 'fmt '); header.setUint32(16, 16, Endian.little);
    header.setUint16(20, 1, Endian.little); header.setUint16(22, channels, Endian.little);
    header.setUint32(24, sampleRate, Endian.little);
    header.setUint32(28, sampleRate * channels * bytesPerSample, Endian.little);
    header.setUint16(32, channels * bytesPerSample, Endian.little); header.setUint16(34, 16, Endian.little);
    ascii(36, 'data'); header.setUint32(40, pcm.length, Endian.little);
    return Uint8List.fromList([...header.buffer.asUint8List(), ...pcm]);
  }

  String _recordingLabel() {
    final minutes = (recordingSeconds ~/ 60).toString().padLeft(2, '0');
    final seconds = (recordingSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  Future<void> pickPhoto() async {
    try {
      final file = await picker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 80,
        maxWidth: 1600,
        maxHeight: 1600,
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      setState(() {
        attachmentBytes = bytes;
        attachmentName = file.name;
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not select photo: $e')),
        );
      }
    }
  }

  void insertEmoji(String emoji) {
    final value = composer.value;
    final start = value.selection.start < 0 ? value.text.length : value.selection.start;
    final end = value.selection.end < 0 ? start : value.selection.end;
    final next = value.text.replaceRange(start, end, emoji);
    composer.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + emoji.length),
    );
    setState(() => emojiOpen = false);
  }

  Future<void> editMessage(Map<String, dynamic> message) async {
    final id = int.tryParse('${message['id']}');
    if (id == null) return;
    final controller = TextEditingController(text: '${message['content'] ?? ''}');
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Row(children: [Container(padding: const EdgeInsets.all(8), decoration: BoxDecoration(color: Theme.of(context).colorScheme.primaryContainer, shape: BoxShape.circle), child: const Icon(Icons.auto_fix_high_rounded)), const SizedBox(width: 10), const Text('Polish your message')]),
        content: TextField(controller: controller, autofocus: true, maxLines: 6, decoration: InputDecoration(hintText: 'Make it better…', filled: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Keep it')),
          FilledButton.icon(onPressed: () => Navigator.pop(context, controller.text.trim()), icon: const Icon(Icons.check_rounded), label: const Text('Update')),
        ],
      ),
    );
    controller.dispose();
    if (result == null || result.isEmpty || !mounted) return;
    try {
      final updated = await widget.api.updateChatMessage(id, result);
      if (mounted) setState(() => messages = messages.map((m) => '${m['id']}' == '$id' ? updated : m).toList());
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(userFacingError(e))));
    }
  }

  Future<void> deleteMessage(Map<String, dynamic> message) async {
    final id = int.tryParse('${message['id']}');
    if (id == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete message?'),
        content: const Text('The message will be marked as deleted. Administrators can still review it.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton.tonal(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      final updated = await widget.api.deleteChatMessage(id);
      if (mounted) setState(() => messages = messages.map((m) => '${m['id']}' == '$id' ? updated : m).toList());
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(userFacingError(e))));
    }
  }

  Future<void> react(Map<String, dynamic> message, String emoji) async {
    final id = int.tryParse('${message['id']}');
    if (id == null) return;
    try {
      final updated = await widget.api.reactToChatMessage(id, emoji);
      if (mounted) setState(() => messages = messages.map((m) => '${m['id']}' == '$id' ? updated : m).toList());
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(userFacingError(e))));
    }
  }

  Future<void> copyMessage(Map<String, dynamic> message) async {
    final text = '${message['content'] ?? ''}';
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copied ✨'), behavior: SnackBarBehavior.floating));
  }

  Future<void> downloadAudio(Map<String, dynamic> message) async {
    final url = '${message['audio_url'] ?? ''}';
    if (url.isEmpty) return;
    try {
      final bytes = message['_audio_bytes'] is Uint8List
          ? message['_audio_bytes'] as Uint8List
          : await widget.api.downloadChatAudio(url);
      await Share.shareXFiles([
        XFile.fromData(
          bytes,
          name: '${message['audio_filename'] ?? 'voice-message.wav'}',
          mimeType: '${message['audio_mimetype'] ?? 'audio/wav'}',
        ),
      ], text: 'Oma team chat voice message');
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(userFacingError(e))),
      );
    }
  }

  Future<void> downloadPhoto(Map<String, dynamic> message) async {

    final id = int.tryParse('${message['id']}');
    final url = '${message['attachment_url'] ?? ''}';
    if (id == null || url.isEmpty) return;
    try {
      final bytes = photoCache[id] ?? await widget.api.downloadChatAttachment(url);
      photoCache[id] = bytes;
      await Share.shareXFiles([
        XFile.fromData(bytes, name: '${message['attachment_filename'] ?? 'chat-photo.jpg'}', mimeType: 'image/jpeg'),
      ], text: 'Oma team chat photo');
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(userFacingError(e))));
    }
  }

  Future<void> showReactionPicker(Map<String, dynamic> message) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Wrap(
          alignment: WrapAlignment.center,
          children: emojiChoices.map((emoji) => InkWell(
            onTap: () { Navigator.pop(context); react(message, emoji); },
            child: Padding(padding: const EdgeInsets.all(12), child: Text(emoji, style: const TextStyle(fontSize: 28))),
          )).toList(),
        ),
      ),
    );
  }

  void _replyTo(Map<String, dynamic> message) {
    setState(() => replyTo = message);
  }

  Future<void> _showMessageActions(Map<String, dynamic> message) async {
    if (!mounted) return;

    final status = '${message['_status'] ?? 'sent'}';
    final pending = status == 'sending';
    final failed = status == 'failed';
    final deleted = message['deleted'] == true;
    final canModify = !pending && !failed && !deleted &&
        (message['sender_user_id'] == AppSession.userId || AppSession.isAdmin);

    final hasText = message['content']?.toString().trim().isNotEmpty == true;
    final hasPhoto =
        message['attachment_url']?.toString().isNotEmpty == true ||
        message['_attachment_bytes'] is Uint8List;
    final hasAudio =
        message['audio_url']?.toString().isNotEmpty == true ||
        message['_audio_bytes'] is Uint8List;

    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) {
        Widget item({
          required String value,
          required IconData icon,
          required String label,
        }) {
          return ListTile(
            dense: true,
            minVerticalPadding: 2,
            leading: Icon(icon),
            title: Text(label),
            onTap: () => Navigator.pop(context, value),
          );
        }

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 2, 10, 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!deleted && !pending && !failed)
                  item(
                    value: 'reply',
                    icon: Icons.reply_rounded,
                    label: 'Reply',
                  ),
                if (!deleted && !pending && !failed)
                  item(
                    value: 'react',
                    icon: Icons.add_reaction_rounded,
                    label: 'React',
                  ),
                if (hasText)
                  item(
                    value: 'copy',
                    icon: Icons.content_copy_rounded,
                    label: 'Copy',
                  ),
                if (canModify)
                  item(
                    value: 'edit',
                    icon: Icons.edit_rounded,
                    label: 'Edit',
                  ),
                if (canModify)
                  item(
                    value: 'delete',
                    icon: Icons.delete_outline_rounded,
                    label: 'Delete',
                  ),
                if (hasPhoto)
                  item(
                    value: 'save',
                    icon: Icons.download_rounded,
                    label: 'Save photo',
                  ),
                if (hasAudio)
                  item(
                    value: 'saveAudio',
                    icon: Icons.download_rounded,
                    label: 'Save voice message',
                  ),
              ],
            ),
          ),
        );
      },
    );

    if (!mounted || action == null) return;

    switch (action) {
      case 'reply':
        _replyTo(message);
        break;
      case 'react':
        await showReactionPicker(message);
        break;
      case 'copy':
        await copyMessage(message);
        break;
      case 'edit':
        await editMessage(message);
        break;
      case 'delete':
        await deleteMessage(message);
        break;
      case 'save':
        await downloadPhoto(message);
        break;
      case 'saveAudio':
        await downloadAudio(message);
        break;
    }
  }

  int? _asInt(dynamic value) {
    if (value is int) return value;
    return int.tryParse(value?.toString() ?? '');
  }

  int _seenByCount(int messageId) {
    final currentUserId = _asInt(AppSession.userId);
    return _readCursors.where((cursor) {
      final userId = _asInt(cursor['user_id']);
      final lastReadId = _asInt(cursor['last_read_message_id']);
      return userId != null &&
          userId != currentUserId &&
          lastReadId != null &&
          lastReadId >= messageId;
    }).length;
  }

  String _quoteText(Map<String, dynamic> message) {
    final deleted = message['deleted'] == true;
    if (deleted) return 'Message deleted';

    final content = '${message['content'] ?? ''}'.trim();
    if (content.isNotEmpty) return content;

    if ('${message['audio_url'] ?? ''}'.isNotEmpty ||
        message['_audio_bytes'] is Uint8List) {
      return 'Voice message';
    }
    if ('${message['attachment_url'] ?? ''}'.isNotEmpty ||
        message['_attachment_bytes'] is Uint8List) {
      return 'Photo';
    }

    return 'Message';
  }

  Widget _quotedMessage(Map<String, dynamic> reply, {String? replyAuthor}) {
    final scheme = Theme.of(context).colorScheme;
    final sender = AppSession.formatUsername((reply['sender_username'] ?? 'User').toString());
    final deleted = reply['deleted'] == true;
    final hasPhoto = '${reply['attachment_url'] ?? ''}'.isNotEmpty ||
        reply['_attachment_bytes'] is Uint8List;
    final quote = _quoteText(reply);
    final replyId = _asInt(reply['id']);

    return InkWell(
      onTap: replyId == null ? null : () => _jumpToMessage(replyId),
      borderRadius: BorderRadius.circular(10),
      child: Container(
      margin: const EdgeInsets.only(top: 4, bottom: 5),
      padding: const EdgeInsets.fromLTRB(8, 5, 8, 5),
      decoration: BoxDecoration(
        color: scheme.surface.withValues(alpha: .55),
        borderRadius: BorderRadius.circular(10),
        border: Border(
          left: BorderSide(
            color: mineQuoteColor(reply),
            width: 3,
          ),
        ),
      ),
      child: Row(
        children: [
          if (hasPhoto) ...[
            Container(
              width: 38,
              height: 38,
              margin: const EdgeInsets.only(right: 8),
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(7),
              ),
              child: const Icon(Icons.photo_outlined, size: 20),
            ),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  replyAuthor == null || replyAuthor.isEmpty ? 'Replying to $sender' : '$replyAuthor → $sender',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: mineQuoteColor(reply),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  quote,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontStyle: deleted ? FontStyle.italic : FontStyle.normal,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
    );
  }

  Color mineQuoteColor(Map<String, dynamic> reply) {
    final isMine = reply['sender_user_id'] == AppSession.userId;
    final scheme = Theme.of(context).colorScheme;
    return isMine ? scheme.primary : scheme.secondary;
  }

  Future<void> _showMentionProfile(Map<String, dynamic> user) async {
    if (!mounted) return;
    final scheme = Theme.of(context).colorScheme;
    final rawId = user['id'];
    final userId = rawId is int ? rawId : int.tryParse(rawId.toString());
    final username = AppSession.formatUsername((user['username'] ?? 'User').toString());
    final role = (user['role'] ?? 'staff').toString();
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      constraints: const BoxConstraints(
        minWidth: double.infinity,
        maxWidth: double.infinity,
      ),
      builder: (context) => SizedBox(
        width: double.infinity,
        height: MediaQuery.sizeOf(context).height,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
              if (userId != null)
                _profileAvatar(
                  userId: userId,
                  url: (user['profile_photo_url'] ?? '').toString(),
                  username: username,
                  radius: 34,
                ),
              const SizedBox(height: 12),
              Text('@' + username, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
              const SizedBox(height: 5),
              Text(
                user['is_admin'] == true ? 'Administrator' : role.toUpperCase(),
                style: TextStyle(color: scheme.onSurfaceVariant, fontWeight: FontWeight.w700, fontSize: 12),
              ),
              if (user['is_active'] == false) ...[
                const SizedBox(height: 8),
                Text('Inactive team member', style: TextStyle(color: scheme.error)),
              ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _profileAvatar({
    required int userId,
    required String url,
    required String username,
    double radius = 18,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final cached = avatarCache[userId];
    if (cached != null) {
      return CircleAvatar(radius: radius, backgroundImage: MemoryImage(cached), backgroundColor: scheme.primaryContainer);
    }
    if (url.isEmpty || userId < 0) {
      return CircleAvatar(
        radius: radius,
        backgroundColor: scheme.primaryContainer,
        child: Text(username.isEmpty ? '?' : username[0].toUpperCase()),
      );
    }
    return FutureBuilder<Uint8List>(
      future: widget.api.downloadChatAttachment(url),
      builder: (context, snapshot) {
        if (snapshot.hasData) {
          avatarCache[userId] = snapshot.data!;
          return CircleAvatar(radius: radius, backgroundImage: MemoryImage(snapshot.data!), backgroundColor: scheme.primaryContainer);
        }
        return CircleAvatar(
          radius: radius,
          backgroundColor: scheme.primaryContainer,
          child: Text(username.isEmpty ? '?' : username[0].toUpperCase()),
        );
      },
    );
  }

  Widget _mentionText(String content, {required bool mine, required Color defaultColor}) {
    final pattern = RegExp(r'(?<![A-Za-z0-9_])@([A-Za-z0-9_.-]{1,50})');
    final spans = <TextSpan>[];
    var cursor = 0;
    for (final match in pattern.allMatches(content)) {
      if (match.start > cursor) spans.add(TextSpan(text: content.substring(cursor, match.start)));
      final username = match.group(1) ?? '';
      Map<String, dynamic>? user;
      for (final candidate in users) {
        if ((candidate['username'] ?? '').toString().toLowerCase() == username.toLowerCase()) {
          user = candidate;
          break;
        }
      }
      spans.add(TextSpan(
        text: match.group(0),
        style: TextStyle(
          fontWeight: FontWeight.w900,
          color: mine ? Colors.white : Theme.of(context).colorScheme.primary,
          decoration: user == null ? TextDecoration.none : TextDecoration.underline,
        ),
        recognizer: user == null ? null : (TapGestureRecognizer()..onTap = () => _showMentionProfile(user!)),
      ));
      cursor = match.end;
    }
    if (cursor < content.length) spans.add(TextSpan(text: content.substring(cursor)));
    return RichText(
      text: TextSpan(
        style: TextStyle(fontSize: 14, height: 1.18, fontWeight: mine ? FontWeight.w600 : FontWeight.w500, color: defaultColor),
        children: spans,
      ),
    );
  }

  Future<void> _loadMentionUsers() async {
    try {
      final result = await widget.api.users();
      if (!mounted) return;
      final loaded = result
          .whereType<Map>()
          .map((user) => Map<String, dynamic>.from(user))
          .toList();
      setState(() {
        users = loaded;
      });
      _onComposerChanged();
    } catch (_) {
      // Chat itself should remain usable if the user directory is unavailable.
    }
  }

  void _onComposerChanged() {
    final text = composer.text;
    final rawCursor = composer.selection.baseOffset;
    final cursor =
        rawCursor < 0 || rawCursor > text.length ? text.length : rawCursor;

    final before = text.substring(0, cursor);
    final match = RegExp(r'(^|\s)@([A-Za-z0-9_.-]*)$').firstMatch(before);

    if (match == null) {
      if (mentionOpen) {
        setState(() {
          mentionOpen = false;
          mentionOptions = [];
        });
      }
      return;
    }

    final query = (match.group(2) ?? '').toLowerCase();
    final candidates = [
      ...users,
      {'id': -1, 'username': 'Annie', 'is_active': true, 'is_bot': true},
    ];
    final filtered = candidates
        .where((user) => user['is_active'] != false)
        .where((user) {
          final username = (user['username'] ?? '').toString().toLowerCase();
          return username.startsWith(query);
        })
        .where((user) => '${user['id'] ?? ''}' != '${AppSession.userId}')
        .take(8)
        .map((user) => Map<String, dynamic>.from(user))
        .toList();

    if (!mounted) return;
    setState(() {
      mentionOptions = filtered;
      mentionOpen = filtered.isNotEmpty;
    });
  }

  void _selectMention(
    Map<String, dynamic> user,
    TextEditingController controller,
  ) {
    final text = controller.text;
    final rawCursor = controller.selection.baseOffset;
    final cursor =
        rawCursor < 0 || rawCursor > text.length ? text.length : rawCursor;

    final before = text.substring(0, cursor);
    final match = RegExp(
      r'(^|\s)@([A-Za-z0-9_.-]*)$',
    ).firstMatch(before);
    if (match == null) return;

    final start = match.start + (match.group(1)?.length ?? 0);
    final mentionUsername = AppSession.formatUsername((user['username'] ?? '').toString());
    final replacement = '@$mentionUsername ';
    final next = text.replaceRange(start, cursor, replacement);

    controller.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(
        offset: start + replacement.length,
      ),
    );

    if (mounted) {
      setState(() {
        mentionOpen = false;
        mentionOptions = [];
      });
    }
  }

  Future<void> _retryFailedMessage(Map<String, dynamic> message) async {
    if (sending) return;
    final content = '${message['content'] ?? ''}';
    final localAttachment = message['_attachment_bytes'];
    final filename = message['attachment_filename']?.toString();
    final localAudio = message['_audio_bytes'];
    final audioName = message['audio_filename']?.toString();
    setState(() {
      messages = messages.where((item) => item['id'] != message['id']).toList();
      composer.text = content;
      composer.selection = TextSelection.collapsed(offset: composer.text.length);
      attachmentBytes = localAttachment is Uint8List ? localAttachment : null;
      attachmentName = filename;
      audioDraftBytes = localAudio is Uint8List ? localAudio : null;
      audioDraftName = audioName;
      final reply = message['reply_to'];
      replyTo = reply is Map ? Map<String, dynamic>.from(reply) : null;
    });
    await send();
  }

  Widget _composer() {
    return SafeArea(
      top: false,
      child: Material(
        elevation: 8,
        color: Theme.of(context).colorScheme.surface,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_annieBusy)
                Padding(
                  padding: const EdgeInsets.only(bottom: 7),
                  child: Row(
                    children: [
                      const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                      const SizedBox(width: 8),
                      Text('Annie is thinking on this phone…', style: Theme.of(context).textTheme.bodySmall),
                    ],
                  ),
                ),
              if (_annieBusy && _annieDraft.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 7, left: 22),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      _annieDraft,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ),
              if (replyTo != null)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(10, 7, 4, 7),
                  decoration: BoxDecoration(
                    color: Theme.of(context)
                        .colorScheme
                        .secondaryContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.reply, size: 18),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          'Replying to ${AppSession.formatUsername((replyTo!['sender_username'] ?? 'user').toString())}: '
                          '${_quoteText(replyTo!)}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        onPressed: () => setState(() => replyTo = null),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ),
              if (replyTo != null) const SizedBox(height: 7),
              if (mentionOpen && mentionOptions.isNotEmpty)
                Container(
                  width: double.infinity,
                  constraints: const BoxConstraints(maxHeight: 210),
                  margin: const EdgeInsets.only(bottom: 6),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: Theme.of(context).colorScheme.outline.withValues(alpha: .35),
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    shrinkWrap: true,
                    itemCount: mentionOptions.length,
                    separatorBuilder: (_, __) => Divider(
                      height: 1,
                      indent: 54,
                      endIndent: 8,
                      color: Theme.of(context).colorScheme.outline.withValues(alpha: .12),
                    ),
                    itemBuilder: (context, index) {
                      final user = mentionOptions[index];
                      final username = AppSession.formatUsername((user['username'] ?? 'User').toString());
                      final isAnnie = user['is_bot'] == true;
                      final scheme = Theme.of(context).colorScheme;
                      return InkWell(
                        onTap: () => _selectMention(user, composer),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          child: Row(
                            children: [
                              if (isAnnie)
                                CircleAvatar(
                                  radius: 18,
                                  backgroundColor: scheme.tertiaryContainer,
                                  child: Icon(
                                    Icons.auto_awesome_rounded,
                                    size: 19,
                                    color: scheme.onTertiaryContainer,
                                  ),
                                )
                              else
                                _profileAvatar(
                                  userId: _asInt(user['id']) ?? -1,
                                  url: (user['profile_photo_url'] ?? '').toString(),
                                  username: username,
                                  radius: 18,
                                ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '@' + username,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    if (isAnnie)
                                      Text(
                                        'Oma business assistant',
                                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                                          color: scheme.onSurfaceVariant,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              TextField(
                controller: composer,
                minLines: 1,
                maxLines: 4,
                textInputAction: TextInputAction.newline,
                decoration: const InputDecoration(
                  hintText: 'Message the team… use @ to mention',
                  border: OutlineInputBorder(),
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                ),
              ),
              if (recordingAudio)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 7),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.errorContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.mic_rounded, color: Theme.of(context).colorScheme.onErrorContainer),
                      const SizedBox(width: 8),
                      Expanded(child: Text('Recording ${_recordingLabel()}')),
                      IconButton(
                        tooltip: 'Cancel',
                        onPressed: cancelAudioRecording,
                        icon: const Icon(Icons.close_rounded),
                      ),
                      IconButton.filled(
                        tooltip: 'Stop',
                        onPressed: stopAudioRecording,
                        icon: const Icon(Icons.stop_rounded),
                      ),
                    ],
                  ),
                )
              else if (audioDraftBytes != null)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 7),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.graphic_eq_rounded),
                      const SizedBox(width: 8),
                      const Expanded(child: Text('Voice message ready to send')),
                      IconButton(
                        tooltip: 'Discard recording',
                        onPressed: () => setState(() {
                          audioDraftBytes = null;
                          audioDraftName = null;
                        }),
                        icon: const Icon(Icons.delete_outline_rounded),
                      ),
                    ],
                  ),
                ),
              if (attachmentBytes != null)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 7),
                  padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Image.memory(attachmentBytes!, width: 54, height: 54, fit: BoxFit.cover, cacheWidth: 108, cacheHeight: 108),
                      const SizedBox(width: 8),
                      Expanded(child: Text(attachmentName ?? 'Photo')),
                      IconButton(
                        onPressed: () => setState(() {
                          attachmentBytes = null;
                          attachmentName = null;
                        }),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ),
              if (emojiOpen)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    children: emojiChoices.map((emoji) => InkWell(
                      onTap: () => insertEmoji(emoji),
                      child: Padding(
                        padding: const EdgeInsets.all(5),
                        child: Text(emoji, style: const TextStyle(fontSize: 22)),
                      ),
                    )).toList(),
                  ),
                ),
              const SizedBox(height: 6),
              Row(
                children: [
                  IconButton(
                    tooltip: 'Emoji',
                    onPressed: () => setState(() => emojiOpen = !emojiOpen),
                    icon: const Icon(Icons.emoji_emotions_outlined),
                  ),
                  IconButton(
                    tooltip: 'Photo',
                    onPressed: recordingAudio || audioDraftBytes != null ? null : pickPhoto,
                    icon: const Icon(Icons.photo_outlined),
                  ),
                  IconButton(
                    tooltip: 'Voice message',
                    onPressed: sending || recordingAudio ? null : startAudioRecording,
                    icon: const Icon(Icons.mic_none_rounded),
                  ),
                  const Spacer(),
                  IconButton.filled(
                  onPressed: send,
                  icon: sending
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                          ),
                        )
                      : const Icon(Icons.send),
                ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _audioWidget(Map<String, dynamic> message) {
    final local = message['_audio_bytes'];
    final url = message['audio_url']?.toString() ?? '';
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: _ChatAudioBubble(
        api: widget.api,
        messageId: _asInt(message['id']),
        url: url,
        localBytes: local is Uint8List ? local : null,
        mimetype: message['audio_mimetype']?.toString(),
      ),
    );
  }

  Widget _photoWidget(Map<String, dynamic> message) {
    final local = message['_attachment_bytes'];
    if (local is Uint8List) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Image.memory(local, width: 260, height: 220, fit: BoxFit.cover, cacheWidth: 520, cacheHeight: 440),
      );
    }
    final id = int.tryParse('${message['id']}');
    final url = '${message['attachment_url'] ?? ''}';
    if (id == null || url.isEmpty) return const SizedBox.shrink();
    if (photoCache[id] != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Image.memory(photoCache[id]!, width: 260, height: 220, fit: BoxFit.cover),
      );
    }
    return FutureBuilder<Uint8List>(
      future: widget.api.downloadChatAttachment(url),
      builder: (context, snapshot) {
        if (snapshot.hasData) {
          photoCache[id] = snapshot.data!;
          return ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.memory(snapshot.data!, width: 260, height: 220, fit: BoxFit.cover),
          );
        }
        return const SizedBox(
          width: 260,
          height: 120,
          child: Center(child: CircularProgressIndicator()),
        );
      },
    );
  }

  Future<void> _jumpToMessage(int id) async {
    final key = messageKeys[id];
    final target = key?.currentContext;
    if (target == null) return;
    await Scrollable.ensureVisible(
      target,
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
      alignment: .35,
    );
  }

  String _lagosTime(dynamic raw) {
    if (raw == null || raw.toString().trim().isEmpty) return '';
    try {
      var value = raw.toString().trim();
      if (!value.endsWith('Z') &&
          !RegExp(r'[+-]\\d{2}:?\\d{2}$').hasMatch(value)) {
        value = '${value}Z';
      }
      final utc = DateTime.parse(value).toUtc();
      final lagos = utc.add(const Duration(hours: 1));
      String two(int n) => n.toString().padLeft(2, '0');
      return '${two(lagos.day)}/${two(lagos.month)}/${lagos.year} ${two(lagos.hour)}:${two(lagos.minute)}';
    } catch (_) {
      return raw.toString().replaceFirst('T', ' ').split('.').first;
    }
  }
  Widget _senderAvatar(Map<String, dynamic> message, String sender) {
    if (message['sender_is_bot'] == true) {
      final scheme = Theme.of(context).colorScheme;
      return CircleAvatar(
        radius: 13,
        backgroundColor: scheme.tertiaryContainer,
        child: Icon(Icons.auto_awesome_rounded, size: 15, color: scheme.onTertiaryContainer),
      );
    }
    final rawId = message['sender_user_id'];
    final userId = rawId is int ? rawId : int.tryParse('$rawId');
    final url = message['sender_profile_photo_url']?.toString() ?? '';
    if (userId == null) {
      final scheme = Theme.of(context).colorScheme;
      return CircleAvatar(
        radius: 13,
        backgroundColor: scheme.primaryContainer,
        child: Text(sender.trim().isEmpty ? '?' : sender.trim()[0].toUpperCase()),
      );
    }
    return _profileAvatar(userId: userId, url: url, username: sender, radius: 13);
  }

  Future<void> _openAnnieSales({bool receiptsOnly = false}) async {
    try {
      final raw = await widget.api.sales();
      if (!mounted) return;
      final rows = raw.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList();
      rows.sort((a, b) => (b['id'] as int? ?? 0).compareTo(a['id'] as int? ?? 0));
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (sheetContext) => SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(sheetContext).height * .78,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          receiptsOnly ? 'Receipts' : 'Sales & order details',
                          style: Theme.of(sheetContext).textTheme.titleLarge,
                        ),
                      ),
                      Text('${rows.length} orders',
                        style: Theme.of(sheetContext).textTheme.bodySmall),
                    ],
                  ),
                ),
                Expanded(
                  child: rows.isEmpty
                      ? const Center(child: Text('No sales are available.'))
                      : ListView.separated(
                          itemCount: rows.length,
                          separatorBuilder: (_, __) => const Divider(height: 1, indent: 16, endIndent: 16),
                          itemBuilder: (_, index) {
                            final sale = rows[index];
                            final id = int.tryParse('${sale['id'] ?? ''}');
                            final order = '${sale['order_id'] ?? 'Order #${sale['id']}'}';
                            final balance = double.tryParse('${sale['product_balance'] ?? sale['product_balance_ngn'] ?? 0}') ?? 0;
                            return ListTile(
                              dense: true,
                              title: Text(order, style: const TextStyle(fontWeight: FontWeight.w700)),
                              subtitle: Text('${sale['customer_name'] ?? 'Customer'} · Outstanding ₦${balance.toStringAsFixed(2)}'),
                              onTap: id == null ? null : () {
                                Navigator.pop(sheetContext);
                                _showAnnieSaleDetail(id, order);
                              },
                              trailing: receiptsOnly && id != null
                                  ? IconButton(
                                      tooltip: 'Share receipt',
                                      icon: const Icon(Icons.receipt_long_rounded),
                                      onPressed: () => _shareAnnieReceipt(id, order),
                                    )
                                  : const Icon(Icons.chevron_right_rounded),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      );
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(userFacingError(error))),
      );
    }
  }

  Future<void> _showAnnieSaleDetail(int saleId, String orderId) async {
    try {
      final sale = await widget.api.saleDetail(saleId);
      if (!mounted) return;
      final items = sale['items'] is List ? (sale['items'] as List) : const [];
      final detailText = [
        orderId,
        'Customer: ${sale['customer_name'] ?? 'Customer'}',
        'Status: ${sale['order_status'] ?? 'Unknown'}',
        'Payment: ${sale['payment_status'] ?? 'Unknown'}',
        'Paid: ₦${(double.tryParse('${sale['amount_paid'] ?? 0}') ?? 0).toStringAsFixed(2)}',
        'Outstanding: ₦${(double.tryParse('${sale['product_balance'] ?? 0}') ?? 0).toStringAsFixed(2)}',
        '',
        ...items.map((item) => '• ${item is Map ? item['product_name'] ?? 'Product' : 'Product'} × ${item is Map ? item['qty'] ?? 1 : 1}'),
      ].join('\n');
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Order details'),
          content: SingleChildScrollView(child: SelectableText(detailText)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Close'),
            ),
            FilledButton.icon(
              onPressed: () {
                Navigator.pop(dialogContext);
                _shareAnnieReceipt(saleId, orderId);
              },
              icon: const Icon(Icons.receipt_long_rounded),
              label: const Text('Receipt'),
            ),
          ],
        ),
      );
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(userFacingError(error))),
      );
    }
  }

  Future<void> _shareAnnieReceipt(int saleId, String orderId) async {
    try {
      final bytes = await widget.api.invoicePdf(saleId);
      await Share.shareXFiles(
        [XFile.fromData(bytes, name: 'Oma-$orderId-Receipt.pdf', mimeType: 'application/pdf')],
        text: 'OmaSales receipt for $orderId',
      );
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(userFacingError(error))),
      );
    }
  }

  String? _annieShortcutFor(Map<String, dynamic> message) {
    if (message['sender_is_bot'] != true || message['deleted'] == true) return null;
    final index = messages.indexOf(message);
    if (index <= 0) return null;
    final prompt = '${messages[index - 1]['content'] ?? ''}'.toLowerCase();
    if (!RegExp(r'(?<![a-z0-9_])@annie\b').hasMatch(prompt)) return null;
    if (RegExp(r'\b(receipt|invoice|proof of payment)\b').hasMatch(prompt)) return 'receipt';
    if (RegExp(r'\b(order|sale)\s*(details?|information|record)\b|\bdetails?\s*(of|for)\s*(the\s*)?(order|sale)\b').hasMatch(prompt)) return 'details';
    if (RegExp(r'\b(sales?\s*(record|history|list)|recorded sales|sale records)\b').hasMatch(prompt)) return 'sales';
    return null;
  }

  Widget _annieActionButtons(String action) {
    final label = switch (action) {
      'receipt' => 'Open receipt',
      'details' => 'View order details',
      _ => 'View sales record',
    };
    final icon = switch (action) {
      'receipt' => Icons.receipt_long_rounded,
      'details' => Icons.search_rounded,
      _ => Icons.point_of_sale_rounded,
    };
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text("Here's a shortcut to the information you requested.",
            style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 4),
          ActionChip(
            avatar: Icon(icon, size: 16),
            label: Text(label),
            visualDensity: VisualDensity.compact,
            onPressed: () => _openAnnieSales(receiptsOnly: action == 'receipt'),
          ),
        ],
      ),
    );
  }

  Widget _messageBubble(Map<String, dynamic> message) {
    final reactions = message['reactions'];
    final mine = message['sender_user_id'] == AppSession.userId;
    final status = message['_status']?.toString() ?? 'sent';
    final pending = status == 'sending';
    final failed = status == 'failed';
    final reply = message['reply_to'];
    final sender = mine
        ? 'Me'
        : (message['sender_is_bot'] == true
            ? 'Annie · AI assistant'
            : AppSession.formatUsername(message['sender_username']?.toString() ?? 'User'));
    final senderId = message['sender_user_id']?.toString() ?? '';
    final messageIndex = messages.indexOf(message);
    final previousMessage =
        messageIndex > 0 ? messages[messageIndex - 1] : null;
    final sameSender = previousMessage != null &&
        (previousMessage['sender_user_id']?.toString() ?? '') == senderId;
    final showSenderMeta = !sameSender;

    final created = _lagosTime(message['created_at']);
    final deleted = message['deleted'] == true;
    final content = message['content']?.toString() ?? '';
    final attachmentUrl = message['attachment_url']?.toString() ?? '';
    final originalContent = message['original_content']?.toString();
    final annieShortcut = _annieShortcutFor(message);
    final scheme = Theme.of(context).colorScheme;

    final bubbleGradient = mine
        ? LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: pending || failed
                ? [
                    scheme.surfaceContainerHighest,
                    scheme.surfaceContainer,
                  ]
                : [
                    scheme.primary,
                    scheme.primary.withValues(alpha: .78),
                    scheme.primaryContainer,
                  ],
          )
        : LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              scheme.surfaceContainerHighest,
              scheme.surface,
            ],
          );

    final messageId = _asInt(message['id']);
    final seenBy = messageId == null ? 0 : _seenByCount(messageId);
    final messageKey =
        messageId == null ? null : (messageKeys[messageId] ??= GlobalKey());
    final maxBubbleWidth = MediaQuery.sizeOf(context).width * .82;

    return Align(
      key: messageKey,
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: GestureDetector(
        onLongPress: failed ? null : () => _showMessageActions(message),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment:
              mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              textDirection: mine ? TextDirection.rtl : TextDirection.ltr,
              children: [
                if (!mine)
                  SizedBox(
                    width: 30,
                    child: showSenderMeta
                        ? _senderAvatar(message, sender)
                        : const SizedBox.shrink(),
                  ),
                const SizedBox(width: 4),
                Flexible(
                  child: ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: maxBubbleWidth),
                        child: IntrinsicWidth(
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 280),
                            curve: Curves.easeOutCubic,
                            margin: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 2,
                            ),
                            padding: const EdgeInsets.fromLTRB(10, 6, 10, 5),
                            decoration: BoxDecoration(
                              gradient: bubbleGradient,
                              borderRadius: BorderRadius.only(
                                topLeft: const Radius.circular(20),
                                topRight: const Radius.circular(20),
                                bottomLeft: Radius.circular(mine ? 20 : 5),
                                bottomRight: Radius.circular(mine ? 5 : 20),
                              ),
                              border: Border.all(
                                color: mine && !pending && !failed
                                    ? Colors.white.withValues(alpha: .22)
                                    : scheme.outline.withValues(alpha: .45),
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 
                                    pending || failed ? .04 : .12,
                                  ),
                                  blurRadius: pending || failed ? 5 : 14,
                                  offset: const Offset(0, 5),
                                ),
                                if (mine && !pending && !failed)
                                  BoxShadow(
                                    color: Colors.white.withValues(alpha: .14),
                                    blurRadius: 1,
                                    offset: const Offset(0, -1),
                                  ),
                              ],
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: mine
                                  ? CrossAxisAlignment.end
                                  : CrossAxisAlignment.start,
                              children: [
                                if (showSenderMeta)
                                  Padding(
                                    padding: EdgeInsets.only(
                                      bottom: 3,
                                      left: mine ? 0 : 1,
                                      right: mine ? 1 : 0,
                                    ),
                                    child: Text(
                                      sender,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w900,
                                        color: mine
                                            ? Colors.white
                                            : scheme.primary,
                                      ),
                                    ),
                                  ),
                                if (deleted && !AppSession.isAdmin)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 8,
                                    ),
                                    decoration: BoxDecoration(
                                      color: scheme.surface.withValues(alpha: .75),
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                    child: Column(
                                      children: [
                                        Icon(
                                          Icons.delete_sweep_rounded,
                                          size: 24,
                                          color: scheme.onSurfaceVariant,
                                        ),
                                        const SizedBox(height: 5),
                                        Text(
                                          'Message deleted',
                                          style: TextStyle(
                                            fontStyle: FontStyle.italic,
                                            color: scheme.onSurfaceVariant,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                if (deleted && AppSession.isAdmin)
                                  Container(
                                    margin: const EdgeInsets.only(bottom: 6),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color: scheme.errorContainer,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      'DELETED',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w800,
                                        color: scheme.onErrorContainer,
                                      ),
                                    ),
                                  ),
                                if (!deleted || AppSession.isAdmin) ...[
                                  if (attachmentUrl.isNotEmpty ||
                                      message['_attachment_bytes'] is Uint8List)
                                    _photoWidget(message),
                                  if ('${message['audio_url'] ?? ''}'.isNotEmpty ||
                                      message['_audio_bytes'] is Uint8List)
                                    _audioWidget(message),
                                  if (reply is Map)
                                    _quotedMessage(
                                      Map<String, dynamic>.from(reply),
                                      replyAuthor: sender,
                                    ),
                                  if (content.isNotEmpty)
                                    _mentionText(
                                      content,
                                      mine: mine,
                                      defaultColor:
                                          mine && !pending && !failed
                                              ? Colors.white
                                              : scheme.onSurface,
                                    ),
                                  if (!deleted && annieShortcut != null)
                                    _annieActionButtons(annieShortcut),
                                  if (message['edited'] == true && !deleted)
                                    Text(
                                      'edited',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontStyle: FontStyle.italic,
                                        color: mine
                                            ? Colors.white70
                                            : scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  if (originalContent != null &&
                                      AppSession.isPrimaryAdmin &&
                                      message['edited'] == true)
                                    Container(
                                      margin: const EdgeInsets.only(top: 6),
                                      padding: const EdgeInsets.all(8),
                                      decoration: BoxDecoration(
                                        color: scheme.tertiaryContainer,
                                        borderRadius: BorderRadius.circular(9),
                                      ),
                                      child: Text(
                                        'Original: ' + originalContent,
                                      ),
                                    ),
                                  if (reactions is Map && reactions.isNotEmpty)
                                    Wrap(
                                      spacing: 4,
                                      children: reactions.entries
                                          .map(
                                            (entry) => ActionChip(
                                              visualDensity:
                                                  VisualDensity.compact,
                                              avatar:
                                                  Text(entry.key.toString()),
                                              label:
                                                  Text(entry.value.toString()),
                                              onPressed: () => react(
                                                message,
                                                entry.key.toString(),
                                              ),
                                            ),
                                          )
                                          .toList(),
                                    ),
                                ],
                                const SizedBox(height: 2),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (pending) ...[
                                      Icon(
                                        Icons.schedule_rounded,
                                        size: 13,
                                        color: scheme.onSurfaceVariant,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        'Sending…',
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w700,
                                          color: scheme.onSurfaceVariant,
                                        ),
                                      ),
                                    ] else if (failed) ...[
                                      Icon(
                                        Icons.error_outline_rounded,
                                        size: 13,
                                        color: scheme.error,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        'Not sent',
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w700,
                                          color: scheme.error,
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      InkWell(
                                        onTap: () =>
                                            _retryFailedMessage(message),
                                        borderRadius: BorderRadius.circular(8),
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 5,
                                            vertical: 2,
                                          ),
                                          child: Text(
                                            'Try Again',
                                            style: TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w900,
                                              color: scheme.primary,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ] else ...[
                                      Text(
                                        created,
                                        style: TextStyle(
                                          fontSize: 10,
                                          color: mine
                                              ? Colors.white.withValues(alpha: .78)
                                              : scheme.onSurfaceVariant,
                                        ),
                                      ),
                                      if (mine) ...[
                                        const SizedBox(width: 5),
                                        Icon(
                                          Icons.done_all_rounded,
                                          size: 13,
                                          color: seenBy > 0
                                              ? const Color(0xFF79D8FF)
                                              : Colors.white.withValues(alpha: .82),
                                        ),
                                        if (seenBy > 0) ...[
                                          const SizedBox(width: 4),
                                          Text(
                                            'Seen by $seenBy',
                                            style: TextStyle(
                                              fontSize: 9,
                                              fontWeight: FontWeight.w700,
                                              color: Colors.white.withValues(alpha: .82),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ],
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                ),
                if (!pending && !failed)
                  Padding(
                    padding: EdgeInsets.only(
                      left: mine ? 0 : 12,
                      right: mine ? 12 : 0,
                    ),
                    child: SizedBox(
                      height: 18,
                      child: IconButton(
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 24,
                          minHeight: 18,
                        ),
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Message actions',
                        onPressed: () => _showMessageActions(message),
                        icon: Icon(
                          Icons.more_horiz_rounded,
                          size: 16,
                          color: scheme.onSurfaceVariant.withValues(alpha: .62),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Team chat'),
        actions: [
          if (AppSession.isPrimaryAdmin)
            IconButton(
              tooltip: 'Private chat with Annie',
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => AnniePrivateChatPage(api: widget.api),
                ),
              ),
              icon: const Icon(Icons.auto_awesome_rounded),
            ),
          IconButton(
            onPressed: () => load(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: loading
          ? const Center(child: BrandLoader())
          : Column(
              children: [
                if (error != null)
                  MaterialBanner(
                    content: Text(error!),
                    actions: [
                      TextButton(
                        onPressed: () => load(),
                        child: const Text('Try Again'),
                      ),
                    ],
                  ),
                if (_showTeamIntro)
                  Padding(
                  padding: const EdgeInsets.fromLTRB(10, 7, 10, 5),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.fromLTRB(11, 9, 11, 9),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                        colors: [Color(0xFF073B2C), Color(0xFF087653)],
                      ),
                      borderRadius: BorderRadius.circular(14),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFF07583F).withValues(alpha: .12),
                          blurRadius: 17,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: .13),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: Colors.white.withValues(alpha: .16)),
                          ),
                          child: const Icon(Icons.forum_rounded, color: Colors.white, size: 20),
                        ),
                        const SizedBox(width: 12),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('OMA TEAM SPACE',
                                style: TextStyle(color: Color(0xFFBCE8D5), fontSize: 9,
                                  fontWeight: FontWeight.w900, letterSpacing: 1.2)),
                              SizedBox(height: 4),
                              Text('Advanced platform AI assistant is in the chat',
                                maxLines: 1, overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: Colors.white, fontSize: 12,
                                  fontWeight: FontWeight.w700)),
                            ],
                          ),
                        ),
                        const Icon(Icons.auto_awesome_rounded,
                          color: Color(0xFFFFA17B), size: 21),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: messages.isEmpty
                      ? const Center(
                          child: Text(
                            'No messages yet. Start the conversation.',
                          ),
                        )
                      : ListView.builder(
                          controller: scroll,
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          itemCount: messages.length,
                          itemBuilder: (_, index) =>
                              _messageBubble(messages[index]),
                        ),
                ),
                _composer(),
              ],
            ),
    );
  }
}

class _ChatAudioBubble extends StatefulWidget {
  const _ChatAudioBubble({required this.api, required this.messageId, required this.url, this.localBytes, this.mimetype});
  final ApiClient api;
  final int? messageId;
  final String url;
  final Uint8List? localBytes;
  final String? mimetype;

  @override
  State<_ChatAudioBubble> createState() => _ChatAudioBubbleState();
}

class _ChatAudioBubbleState extends State<_ChatAudioBubble> {
  final AudioPlayer player = AudioPlayer();
  StreamSubscription<Duration>? positionSubscription;
  StreamSubscription<Duration?>? durationSubscription;
  Duration position = Duration.zero;
  Duration? duration;
  bool loading = false;
  String? error;

  @override
  void initState() {
    super.initState();
    positionSubscription = player.positionStream.listen((value) {
      if (mounted) setState(() => position = value);
    });
    durationSubscription = player.durationStream.listen((value) {
      if (mounted) setState(() => duration = value);
    });
  }

  @override
  void dispose() {
    positionSubscription?.cancel();
    durationSubscription?.cancel();
    player.dispose();
    super.dispose();
  }

  Future<void> toggle() async {
    if (loading) return;
    try {
      if (player.playing) { await player.pause(); return; }
      if (player.processingState == ProcessingState.completed) await player.seek(Duration.zero);
      if (player.audioSource == null) {
        setState(() { loading = true; error = null; });
        if (widget.messageId == null) {
          throw StateError('This voice message is not ready for playback.');
        }
        final url = await widget.api.chatAudioPlaybackUrl(widget.messageId!);
        await player.setUrl(url);
      }
      setState(() => loading = false);
      await player.play();
    } catch (e) {
      if (mounted) setState(() { loading = false; error = e.toString(); });
    }
  }

  String _durationLabel(Duration value) {
    final minutes = value.inMinutes.toString().padLeft(2, '0');
    final seconds = (value.inSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    final total = duration ?? Duration.zero;
    final maxMs = total.inMilliseconds <= 0 ? 1 : total.inMilliseconds;
    final currentMs = position.inMilliseconds.clamp(0, maxMs);
    return Container(
      width: 250,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface.withValues(alpha: .18),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: toggle,
            icon: loading
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : Icon(player.playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
          ),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Slider(
                  value: currentMs.toDouble(),
                  max: maxMs.toDouble(),
                  onChanged: duration == null ? null : (value) => player.seek(Duration(milliseconds: value.round())),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: Text(
                    _durationLabel(position > total && total > Duration.zero ? total : position),
                    style: const TextStyle(fontSize: 10),
                  ),
                ),
              ],
            ),
          ),
          if (error != null)
            const Padding(
              padding: EdgeInsets.only(left: 4),
              child: Icon(Icons.error_outline_rounded, size: 18),
            ),
        ],
      ),
    );
  }
}