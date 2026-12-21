import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../services/annie_local_ai.dart';

class DownloadResourcesPage extends StatefulWidget {
  const DownloadResourcesPage({super.key});

  @override
  State<DownloadResourcesPage> createState() => _DownloadResourcesPageState();
}

class _DownloadResourcesPageState extends State<DownloadResourcesPage> {
  final AnnieLocalAi _annie = AnnieLocalAi.instance;
  bool _installed = false;
  bool _running = false;
  double _progress = 0;
  int _partialBytes = 0;
  String _status = 'Checking this device…';

  @override
  void initState() {
    super.initState();
    if (kIsWeb) {
      _status = 'Annie’s downloadable model is available in the Android app.';
    } else {
      _refresh();
    }
  }

  Future<void> _refresh() async {
    final installed = await _annie.isModelDownloaded();
    final partial = installed ? 0 : await _annie.partialDownloadBytes();
    if (!mounted) return;
    setState(() {
      _installed = installed;
      _partialBytes = partial;
      _progress = installed
          ? 1
          : (partial / AnnieLocalAi.expectedModelBytes).clamp(0.0, 1.0);
      _status = installed
          ? 'Installed and ready for on-device use'
          : partial > 0
              ? 'Paused — saved progress is ready to resume'
              : 'Not downloaded yet';
    });
  }

  String _size(int bytes) =>
      '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

  Future<void> _startOrResume() async {
    if (kIsWeb || _running || _installed) return;
    setState(() {
      _running = true;
      _status = 'Connecting to Hugging Face…';
    });
    try {
      await _annie.downloadModel(
        onProgress: (value) {
          if (!mounted) return;
          setState(() {
            _progress = value;
            _partialBytes = (value * AnnieLocalAi.expectedModelBytes).round();
          });
        },
        onStatus: (value) {
          if (!mounted) return;
          setState(() => _status = value);
        },
      );
      await _refresh();
    } catch (error) {
      if (mounted) {
        setState(() => _status = 'Download needs attention: $error');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Annie download: $error')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _running = false;
        });
        await _refresh();
      }
    }
  }

  Future<void> _pause() async {
    await _annie.pauseDownload();
    if (!mounted) return;
    setState(() {
      _running = false;
      _status = 'Paused — downloaded data is saved on this phone';
    });
    await _refresh();
  }

  Future<void> _openModelSource() async {
    final uri = Uri.parse(
      'https://huggingface.co/Qwen/Qwen2.5-0.5B-Instruct-GGUF/tree/9217f5d',
    );
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final percent = (_progress * 100).clamp(0, 100).toStringAsFixed(0);
    return Scaffold(
      appBar: AppBar(title: const Text('Download Resources')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  scheme.primary,
                  scheme.primary.withValues(alpha: .82),
                ],
              ),
              borderRadius: BorderRadius.circular(22),
            ),
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.cloud_download_rounded, color: Colors.white, size: 30),
                SizedBox(height: 12),
                Text('Your offline resources',
                  style: TextStyle(color: Colors.white, fontSize: 21,
                    fontWeight: FontWeight.w900)),
                SizedBox(height: 5),
                Text('Download large resources once. Interrupted downloads keep their progress so you can resume later.',
                  style: TextStyle(color: Colors.white70, height: 1.45)),
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (kIsWeb)
            const Card(child: ListTile(
              leading: Icon(Icons.phone_android_rounded),
              title: Text('Available in the Android app'),
              subtitle: Text('Download Annie AI on your Android device from More → Download resources.'),
            ))
          else
          Card(
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Container(
                      width: 48, height: 48,
                      decoration: BoxDecoration(
                        color: scheme.primaryContainer,
                        borderRadius: BorderRadius.circular(15),
                      ),
                      child: Icon(Icons.psychology_alt_rounded,
                        color: scheme.onPrimaryContainer, size: 27),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Annie AI',
                          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
                        SizedBox(height: 2),
                        Text('Qwen2.5 0.5B Instruct · GGUF Q4_K_M',
                          style: TextStyle(fontSize: 11)),
                      ],
                    )),
                    if (_installed)
                      Icon(Icons.check_circle_rounded, color: scheme.primary),
                  ]),
                  const SizedBox(height: 16),
                  Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                    const Text('Download progress',
                      style: TextStyle(fontWeight: FontWeight.w800)),
                    Text('$percent%',
                      style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w900)),
                  ]),
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: LinearProgressIndicator(
                      value: _running && _progress == 0 ? null : _progress,
                      minHeight: 9,
                    ),
                  ),
                  const SizedBox(height: 9),
                  Text(
                    _running && _status.startsWith('Waiting')
                        ? _status
                        : '$_status',
                    style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${_size(_partialBytes)} of about 491 MB saved on this phone',
                    style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 11),
                  ),
                  const SizedBox(height: 14),
                  if (_installed)
                    SizedBox(width: double.infinity, child: FilledButton.icon(
                      onPressed: null,
                      icon: const Icon(Icons.check_rounded),
                      label: const Text('Installed and ready'),
                    ))
                  else if (_running)
                    SizedBox(width: double.infinity, child: OutlinedButton.icon(
                      onPressed: _pause,
                      icon: const Icon(Icons.pause_rounded),
                      label: const Text('Pause download'),
                    ))
                  else
                    SizedBox(width: double.infinity, child: FilledButton.icon(
                      onPressed: _startOrResume,
                      icon: Icon(_partialBytes > 0
                          ? Icons.play_arrow_rounded
                          : Icons.download_rounded),
                      label: Text(_partialBytes > 0
                          ? 'Resume download'
                          : 'Download Annie AI'),
                    )),
                  const SizedBox(height: 8),
                  Center(child: TextButton.icon(
                    onPressed: _openModelSource,
                    icon: const Icon(Icons.open_in_new, size: 16),
                    label: const Text('Model source: Hugging Face'),
                  )),
                  const Divider(height: 22),
                  const Text(
                    'The model runs locally on compatible 64-bit ARM Android devices. Oma business data is not sent to Hugging Face. Live business updates and posting Annie replies still require internet.',
                    style: TextStyle(fontSize: 11, height: 1.45),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Card(child: ListTile(
            leading: Icon(Icons.library_add_outlined, color: scheme.primary),
            title: const Text('More resources coming'),
            subtitle: const Text(
              'Future offline guides, help packs and optional AI resources will be listed here with their sizes and download status.',
            ),
          )),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: _refresh,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Refresh resource status'),
          ),
        ],
      ),
    );
  }
}
