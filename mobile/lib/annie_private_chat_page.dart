import 'package:flutter/material.dart';

import 'brand_loader.dart';
import 'core/network_errors.dart';
import 'data/api_client.dart';
import 'data/app_session.dart';

class AnniePrivateChatPage extends StatefulWidget {
  const AnniePrivateChatPage({super.key, required this.api});

  final ApiClient api;

  @override
  State<AnniePrivateChatPage> createState() => _AnniePrivateChatPageState();
}

class _AnniePrivateChatPageState extends State<AnniePrivateChatPage> {
  final TextEditingController composer = TextEditingController();
  final ScrollController scroll = ScrollController();
  final List<Map<String, dynamic>> messages = [];
  bool loading = true;
  bool sending = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (!AppSession.isPrimaryAdmin) {
      loading = false;
      _error = 'This private conversation is available only to the primary admin.';
    } else {
      load();
    }
  }

  @override
  void dispose() {
    composer.dispose();
    scroll.dispose();
    super.dispose();
  }

  Future<void> load() async {
    if (!AppSession.isPrimaryAdmin) {
      if (mounted) {
        setState(() {
          loading = false;
          _error = 'This private conversation is available only to the primary admin.';
        });
      }
      return;
    }
    if (mounted) {
      setState(() {
        _error = null;
        loading = messages.isEmpty;
      });
    }
    try {
      final rows = await widget.api.anniePrivateMessages();
      if (!mounted) return;
      setState(() {
        messages
          ..clear()
          ..addAll(rows.whereType<Map>().map((row) => Map<String, dynamic>.from(row)));
        loading = false;
      });
      _scrollToBottom();
    } catch (error) {
      if (mounted) {
        setState(() {
          loading = false;
          _error = userFacingError(error);
        });
      }
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (scroll.hasClients) {
        scroll.animateTo(
          scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> send() async {
    if (!AppSession.isPrimaryAdmin) return;
    final text = composer.text.trim();
    if (text.isEmpty || sending) return;
    setState(() => sending = true);
    composer.clear();
    try {
      final result = await widget.api.sendAnniePrivateMessage(text);
      if (!mounted) return;
      setState(() {
        final admin = result['admin_message'];
        final assistant = result['assistant_message'];
        if (admin is Map) messages.add(Map<String, dynamic>.from(admin));
        if (assistant is Map) messages.add(Map<String, dynamic>.from(assistant));
        sending = false;
      });
      _scrollToBottom();
    } catch (error) {
      if (!mounted) return;
      composer.text = text;
      setState(() => sending = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(userFacingError(error))),
      );
    }
  }

  String? _draftFrom(String content) {
    final marker = content.indexOf('TEAM MEMO');
    if (marker < 0) return null;
    return content.substring(marker).trim();
  }

  Future<void> sendDraft(String content) async {
    if (!AppSession.isPrimaryAdmin) return;
    final draft = _draftFrom(content);
    if (draft == null || sending) return;
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Send memo to the whole team?'),
        content: SingleChildScrollView(child: Text(draft)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep editing'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Send to Team'),
          ),
        ],
      ),
    );
    if (approved != true) return;

    setState(() => sending = true);
    try {
      final result = await widget.api.sendAnnieMemoToTeam(draft);
      if (!mounted) return;
      final ack = result['private_message'];
      setState(() {
        if (ack is Map) messages.add(Map<String, dynamic>.from(ack));
        sending = false;
      });
      _scrollToBottom();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Annie sent the memo to team chat.')),
      );
    } catch (error) {
      if (mounted) {
        setState(() => sending = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(userFacingError(error))),
        );
      }
    }
  }

  Widget _bubble(Map<String, dynamic> message) {
    final isAdmin = message['sender'] == 'admin';
    final content = message['content']?.toString() ?? '';
    final draft = !isAdmin && message['is_team_draft'] == true;
    final scheme = Theme.of(context).colorScheme;
    return Align(
      alignment: isAdmin ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * .86),
        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        padding: const EdgeInsets.fromLTRB(13, 10, 13, 10),
        decoration: BoxDecoration(
          color: isAdmin ? scheme.primaryContainer : scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(17),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(isAdmin ? 'You' : 'Annie · Private PA',
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800,
                color: isAdmin ? scheme.onPrimaryContainer : scheme.primary)),
            const SizedBox(height: 5),
            SelectableText(content),
            if (draft) ...[
              const SizedBox(height: 9),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: sending ? null : () => sendDraft(content),
                  icon: const Icon(Icons.send_rounded, size: 17),
                  label: const Text('Review & Send to Team'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Annie · Private PA'),
            Text('Private to the primary admin',
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.normal)),
          ],
        ),
        actions: [
          IconButton(onPressed: load, icon: const Icon(Icons.refresh_rounded)),
        ],
      ),
      body: loading
          ? const Center(child: BrandLoader())
          : !AppSession.isPrimaryAdmin || _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.lock_outline_rounded,
                          size: 42,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          _error ?? 'This private conversation is available only to the primary admin.',
                          textAlign: TextAlign.center,
                        ),
                        if (AppSession.isPrimaryAdmin) ...[
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            onPressed: load,
                            icon: const Icon(Icons.refresh_rounded),
                            label: const Text('Try again'),
                          ),
                        ],
                      ],
                    ),
                  ),
                )
              : Column(
                  children: [
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.primaryContainer.withValues(alpha: .45),
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: const Text(
                    'Your private workspace with Annie. Ask about Oma, organise work, or ask her to draft a team memo. Nothing is posted to team chat until you approve it.',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
                Expanded(
                  child: messages.isEmpty
                      ? const Center(child: Text('Your private conversation with Annie starts here.'))
                      : ListView.builder(
                          controller: scroll,
                          padding: const EdgeInsets.symmetric(vertical: 7),
                          itemCount: messages.length,
                          itemBuilder: (_, index) => _bubble(messages[index]),
                        ),
                ),
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 5, 10, 8),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: TextField(
                            controller: composer,
                            minLines: 1,
                            maxLines: 5,
                            textCapitalization: TextCapitalization.sentences,
                            decoration: InputDecoration(
                              hintText: 'Message your private assistant…',
                              filled: true,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(24),
                                borderSide: BorderSide.none,
                              ),
                              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                            ),
                            onSubmitted: (_) => send(),
                          ),
                        ),
                        const SizedBox(width: 7),
                        IconButton.filled(
                          onPressed: sending ? null : send,
                          icon: sending
                              ? const SizedBox(width: 18, height: 18,
                                  child: CircularProgressIndicator(strokeWidth: 2))
                              : const Icon(Icons.arrow_upward_rounded),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}
